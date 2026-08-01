import os
import sys
import time
import requests
from urllib.parse import urlparse

def download_file(url: str, dest_path: str, max_retries: int = 20, backoff_factor: float = 2.0):
    """
    Downloads a file with automatic resume and retry capabilities.
    Handles timeouts by dropping the connection and resuming from the last written byte.
    """
    # If destination path is a directory, extract filename from URL
    if os.path.isdir(dest_path):
        parsed_url = urlparse(url)
        filename = os.path.basename(parsed_url.path)
        if not filename:
            filename = "downloaded_data.zip"
        dest_path = os.path.join(dest_path, filename)

    print(f"Target file path: {dest_path}")
    
    headers = {}
    temp_path = dest_path + ".part"
    written_bytes = 0

    # Check if a partial download already exists
    if os.path.exists(temp_path):
        written_bytes = os.path.getsize(temp_path)
        # Ask server for data starting from our current file size
        headers["Range"] = f"bytes={written_bytes}-"
        print(f"Resuming download from byte {written_bytes}...")
    else:
        print("Starting fresh download...")

    retry_count = 0
    delay = 1.0

    while retry_count < max_retries:
        try:
            # 15 second connection timeout, 30 second read timeout
            response = requests.get(url, headers=headers, stream=True, timeout=(15, 30))
            
            # If server doesn't support range/resume, restart from scratch
            status_code = response.status_code
            if status_code == 200:
                # Server ignored Range header or we started fresh
                if written_bytes > 0:
                    print("Server does not support resuming. Restarting from scratch...")
                    written_bytes = 0
                mode = "wb"
            elif status_code == 206:
                # Partial content, resume is working
                mode = "ab"
                print("Server confirmed resume (HTTP 206 Partial Content).")
            elif status_code == 416:
                # Requested range not satisfiable (likely file already fully downloaded)
                print("Requested range not satisfiable. The file may already be fully downloaded.")
                # Rename .part to final destination if it matches expected size
                if os.path.exists(temp_path):
                    os.rename(temp_path, dest_path)
                return True
            else:
                print(f"Server returned HTTP status code: {status_code}")
                response.raise_for_status()

            total_size = int(response.headers.get('content-length', 0)) + written_bytes

            # Write chunk-by-chunk to avoid memory overhead and monitor timeouts
            with open(temp_path, mode) as f:
                for chunk in response.iter_content(chunk_size=8192):
                    if chunk:
                        f.write(chunk)
                        written_bytes += len(chunk)
                        
                        # Print progress
                        if total_size > written_bytes:
                            percent = (written_bytes / total_size) * 100
                            sys.stdout.write(f"\rProgress: {percent:.2f}% ({written_bytes}/{total_size} bytes)")
                        else:
                            sys.stdout.write(f"\rProgress: {written_bytes} bytes downloaded")
                        sys.stdout.flush()

            # Successfully completed without timeout
            print("\nDownload finished successfully.")
            if os.path.exists(temp_path):
                os.rename(temp_path, dest_path)
            return True

        except (requests.exceptions.RequestException, IOError) as e:
            retry_count += 1
            print(f"\nConnection error/timeout occurred: {e}")
            if retry_count >= max_retries:
                print("Maximum retries reached. Download failed.")
                return False
            
            # Recalculate range header for the next resume attempt
            if os.path.exists(temp_path):
                written_bytes = os.path.getsize(temp_path)
                headers["Range"] = f"bytes={written_bytes}-"
            
            # Sleep with exponential backoff before retrying
            print(f"Retrying in {delay} seconds (Attempt {retry_count}/{max_retries})...")
            time.sleep(delay)
            delay = min(delay * backoff_factor, 60.0)

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python3 download_large_file.py <URL> <destination_directory_or_file_path>")
        sys.exit(1)
        
    url_arg = sys.argv[1]
    dest_arg = sys.argv[2]
    download_file(url_arg, dest_arg)
