import os
import sys
import requests
import argparse
from bs4 import BeautifulSoup

def login_lobster(email, password):
    print("Logging into php.lobsterdata.com...")
    session = requests.Session()
    
    # 1. Initialize session and cookies
    session.get("https://php.lobsterdata.com/SignIn.php")
    
    # 2. POST credentials to login.php
    login_url = "https://php.lobsterdata.com/login.php"
    payload = {
        "login": email,
        "pwd": password,
        "sign in": "sign in"
    }
    
    response = session.post(login_url, data=payload)
    
    # Verify success by checking if we were redirected to requestdata.php or data_archive.php
    if "SignIn.php" in response.url or response.status_code != 200:
        print("Error: Login failed. LOBSTER returned Status 401 (Unauthorized).")
        print("Please double check that the LOBSTER_USER and LOBSTER_PWD in your ~/.bash_secrets file are correct.")
        sys.exit(1)
        
    print("Login successful.")
    return session

def list_archive(session):
    print("Fetching archive list from php.lobsterdata.com...")
    url = "https://php.lobsterdata.com/data_archive.php"
    response = session.get(url)
    
    soup = BeautifulSoup(response.text, "html.parser")
    
    # Parse the table containing datasets
    tables = soup.find_all("table")
    if not tables:
        print("No tables found in data_archive.php. Your session might have expired.")
        return []
        
    archive_table = tables[0]
    rows = archive_table.find_all("tr")
    
    datasets = []
    for row in rows[1:]:  # Skip header row
        cols = row.find_all("td")
        if len(cols) < 5:
            continue
            
        symbol = cols[0].text.strip()
        # Handle table structure differences (some tables have a 'Name' column at index 1)
        if len(cols) >= 6:
            start_date = cols[2].text.strip()
            end_date = cols[3].text.strip()
            level = cols[4].text.strip()
            size_str = cols[5].text.strip()
        else:
            start_date = cols[1].text.strip()
            end_date = cols[2].text.strip()
            level = cols[3].text.strip()
            size_str = cols[4].text.strip()
        
        # Find download link
        download_link = None
        anchors = row.find_all("a", href=True)
        for a in anchors:
            if "download.php" in a["href"]:
                download_link = a["href"]
                if not download_link.startswith("http"):
                    # Handle relative URLs correctly
                    download_link = "https://php.lobsterdata.com/" + download_link.lstrip("/")
                break
                
        if download_link:
            # Extract id from query parameters (e.g., id=583710)
            dataset_id = "unknown"
            if "id=" in download_link:
                parts = download_link.split("id=")
                if len(parts) > 1:
                    # Strip any other query params if present (e.g. id=123&file=...)
                    dataset_id = parts[1].split("&")[0]
            
            datasets.append({
                "id": dataset_id,
                "symbol": symbol,
                "start_date": start_date,
                "end_date": end_date,
                "level": level,
                "size": size_str,
                "url": download_link
            })
            
    return datasets

def delete_archive(session, archive_id):
    url = "https://php.lobsterdata.com/delete.php"
    
    # Payload for deletion check form
    payload = {
        "delete[]": [str(archive_id)]
    }
    
    print(f"Sending delete request for Archive ID {archive_id} to LOBSTER...")
    response = session.post(url, data=payload)
    
    if response.status_code == 200:
        # Check archive list again to verify deletion
        print("Delete request sent. Verifying deletion...")
        remaining = list_archive(session)
        is_deleted = not any(d["id"] == str(archive_id) for d in remaining)
        if is_deleted:
            print(f"Successfully deleted Archive ID {archive_id} from your LOBSTER account.")
            return True
        else:
            print(f"Error: Archive ID {archive_id} is still present in your account archive.")
            return False
    else:
        print(f"Error: Server returned status code {response.status_code} during deletion.")
        return False

def download_file(session, download_url, output_path):
    print(f"Starting chunked stream download from {download_url}...")
    
    # Use streaming to avoid loading the whole file into memory and prevent timeouts
    # Set timeout=None to allow long-running downloads for large files
    response = session.get(download_url, stream=True, timeout=None)
    
    if response.status_code != 200:
        print(f"Error: Server returned status code {response.status_code}")
        return False
        
    total_size = int(response.headers.get('content-length', 0))
    block_size = 1024 * 1024  # 1 MB chunk size
    
    downloaded = 0
    with open(output_path, "wb") as f:
        for chunk in response.iter_content(chunk_size=block_size):
            if chunk:
                f.write(chunk)
                downloaded += len(chunk)
                if total_size > 0:
                    percent = (downloaded / total_size) * 100
                    mb_downloaded = downloaded / (1024 * 1024)
                    mb_total = total_size / (1024 * 1024)
                    sys.stdout.write(f"\rProgress: {mb_downloaded:.1f} MB / {mb_total:.1f} MB ({percent:.1f}%)")
                    sys.stdout.flush()
                else:
                    mb_downloaded = downloaded / (1024 * 1024)
                    sys.stdout.write(f"\rDownloaded: {mb_downloaded:.1f} MB")
                    sys.stdout.flush()
                    
    print("\nDownload complete.")
    return True

def main():
    parser = argparse.ArgumentParser(description="Download and manage archives on php.lobsterdata.com")
    parser.add_argument("--list", action="store_true", help="List available archives and exit")
    parser.add_argument("--id", help="Database archive ID to download")
    parser.add_argument("--output", help="Destination file path (e.g. data/AAPL.7z)")
    parser.add_argument("--delete", help="Database archive ID to delete from your LOBSTER account")
    parser.add_argument("--extract", action="store_true", help="Extract the downloaded archive automatically using py7zr/zipfile")
    
    args = parser.parse_args()
    
    # Retrieve credentials from environment
    email = os.getenv("LOBSTER_USER")
    password = os.getenv("LOBSTER_PWD")
    
    if not email or not password:
        print("Error: LOBSTER_USER and LOBSTER_PWD environment variables must be set.")
        print("Please export them in your shell or define them in your ~/.bash_secrets file.")
        sys.exit(1)
        
    session = login_lobster(email, password)
    
    if args.delete:
        success = delete_archive(session, args.delete)
        if not success:
            sys.exit(1)
        return

    datasets = list_archive(session)
    
    if args.list:
        print("\nAvailable Archives in your LOBSTER account:")
        print(f"{'ID':<10} | {'Symbol':<10} | {'Start Date':<12} | {'End Date':<12} | {'Levels':<8} | {'File Size (KB)':<12}")
        print("-" * 75)
        for d in datasets:
            print(f"{d['id']:<10} | {d['symbol']:<10} | {d['start_date']:<12} | {d['end_date']:<12} | {d['level']:<8} | {d['size']:<12}")
        return
        
    if args.id:
        # Find the requested dataset
        target = None
        for d in datasets:
            if d["id"] == args.id:
                target = d
                break
                
        if not target:
            print(f"Error: Archive ID '{args.id}' not found in your account.")
            sys.exit(1)
            
        output_path = args.output
        if not output_path:
            # Generate default output name
            output_path = f"data/{target['symbol']}_{target['start_date']}_{target['end_date']}_{target['level']}.7z"
            
        os.makedirs(os.path.dirname(output_path) or ".", exist_ok=True)
        success = download_file(session, target["url"], output_path)
        if not success:
            sys.exit(1)
            
        if args.extract:
            extract_dir = os.path.splitext(output_path)[0]
            print(f"Extracting archive to {extract_dir}...")
            os.makedirs(extract_dir, exist_ok=True)
            
            if output_path.endswith(".7z"):
                # Try native 7za first for speed and memory efficiency
                try:
                    import subprocess
                    print("Attempting extraction using native 7za...")
                    result = subprocess.run(
                        ["7za", "x", output_path, f"-o{extract_dir}", "-y"],
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        text=True
                    )
                    if result.returncode == 0:
                        print(f"Extraction successful: {extract_dir}")
                    else:
                        raise RuntimeError(f"7za exited with code {result.returncode}")
                except Exception as e_7za:
                    print(f"Native 7za extraction failed or not found ({e_7za}). Falling back to py7zr...")
                    try:
                        import py7zr
                        with py7zr.SevenZipFile(output_path, mode='r') as archive:
                            archive.extractall(path=extract_dir)
                        print(f"Extraction successful: {extract_dir}")
                    except Exception as e:
                        print(f"Error extracting .7z archive: {e}")
                        sys.exit(1)
            elif output_path.endswith(".zip"):
                try:
                    import zipfile
                    with zipfile.ZipFile(output_path, 'r') as archive:
                        archive.extractall(path=extract_dir)
                    print(f"Extraction successful: {extract_dir}")
                except Exception as e:
                    print(f"Error extracting .zip archive: {e}")
                    sys.exit(1)
            else:
                print(f"Unsupported archive format for extraction: {output_path}")
    else:
        print("Error: Please specify an archive ID to download with --id, or use --list to see available archives.")

if __name__ == "__main__":
    main()
