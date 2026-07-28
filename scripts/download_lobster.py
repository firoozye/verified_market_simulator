import os
import sys
import requests
import argparse

def login_lobster(email, password):
    print("Logging into lobsterdata.com REST API...")
    
    # LOBSTER uses separate token endpoints depending on the account type.
    # We will try the individual/student user token first, and fall back to university login.
    login_url = "https://lobsterdata.com/api/individual-user/token"
    payload = {
        "email": email,
        "password": password
    }
    
    try:
        response = requests.post(login_url, json=payload, headers={"Content-Type": "application/json"})
        if response.status_code == 200:
            token = response.json().get("access_token")
            print("Login successful (Individual / Student account).")
            return token, "individual"
        elif response.status_code == 401:
            # Try the university administrator login endpoint
            uni_url = "https://lobsterdata.com/api/university/token"
            response_uni = requests.post(uni_url, json=payload, headers={"Content-Type": "application/json"})
            if response_uni.status_code == 200:
                token = response_uni.json().get("access_token")
                print("Login successful (University admin account).")
                return token, "university"
    except Exception as e:
        print(f"Error connecting to login endpoints: {e}")
        sys.exit(1)
        
    print("\nError: Login failed. LOBSTER returned Status 401 (Unauthorized) for both student and university endpoints.")
    print("Please double check that your email and password are correct.")
    print(f"Current email tested: {email}")
    sys.exit(1)

def list_requests(token, account_type):
    print("Fetching list of your LOBSTER data requests...")
    # University/admin users typically manage accounts, requests are retrieved via the individual endpoint.
    url = "https://lobsterdata.com/api/individual-user/request/list"
    headers = {
        "Authorization": f"Bearer {token}"
    }
    
    response = requests.get(url, headers=headers)
    if response.status_code != 200:
        print(f"Error: Failed to fetch requests. Status {response.status_code} | {response.text}")
        return []
        
    try:
        return response.json()
    except Exception as e:
        print(f"Error parsing requests JSON: {e}")
        return []

def download_request(token, request_id, output_path):
    print(f"Starting streaming download for Request ID {request_id}...")
    url = f"https://lobsterdata.com/api/individual-user/request/download/{request_id}"
    headers = {
        "Authorization": f"Bearer {token}"
    }
    
    # Stream the file chunk by chunk to avoid out-of-memory errors and timeout limits
    response = requests.get(url, headers=headers, stream=True, timeout=None)
    
    if response.status_code != 200:
        print(f"Error: Server returned status code {response.status_code}")
        try:
            print("Server message:", response.json().get("detail", response.text))
        except:
            print("Server message:", response.text)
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
                    mb_download = downloaded / (1024 * 1024)
                    mb_total = total_size / (1024 * 1024)
                    sys.stdout.write(f"\rProgress: {mb_download:.1f} MB / {mb_total:.1f} MB ({percent:.1f}%)")
                    sys.stdout.flush()
                else:
                    mb_download = downloaded / (1024 * 1024)
                    sys.stdout.write(f"\rDownloaded: {mb_download:.1f} MB")
                    sys.stdout.flush()
                    
    print("\nDownload complete.")
    return True

def main():
    parser = argparse.ArgumentParser(description="Download data archives from lobsterdata.com using REST API")
    parser.add_argument("--list", action="store_true", help="List your requested datasets and exit")
    parser.add_argument("--id", help="Request/Task ID to download")
    parser.add_argument("--output", help="Destination file path (e.g. data/AAPL.zip)")
    
    args = parser.parse_args()
    
    email = os.getenv("LOBSTER_USER")
    password = os.getenv("LOBSTER_PWD")
    
    if not email or not password:
        print("Error: LOBSTER_USER and LOBSTER_PWD environment variables must be set.")
        print("Please export them in your shell or define them in your ~/.bash_secrets file.")
        sys.exit(1)
        
    token, account_type = login_lobster(email, password)
    
    requests_list = list_requests(token, account_type)
    
    if args.list:
        print("\nYour LOBSTER Data Requests:")
        print(f"{'ID/Task':<10} | {'Symbol':<10} | {'Start Date':<12} | {'End Date':<12} | {'Levels':<8} | {'Status':<12}")
        print("-" * 70)
        
        for req in requests_list:
            req_id = req.get("id", req.get("task_id", "N/A"))
            symbol = req.get("symbol", "N/A")
            start = req.get("start_date", req.get("start", "N/A"))
            end = req.get("end_date", req.get("end", "N/A"))
            level = req.get("level", "N/A")
            status = req.get("status", "N/A")
            print(f"{req_id:<10} | {symbol:<10} | {start:<12} | {end:<12} | {level:<8} | {status:<12}")
        return
        
    if args.id:
        # Find requested dataset in list to get default filename if none provided
        target = None
        for req in requests_list:
            req_id = str(req.get("id", req.get("task_id", "")))
            if req_id == str(args.id):
                target = req
                break
                
        output_path = args.output
        if not output_path:
            if target:
                output_path = f"data/{target.get('symbol', 'data')}_{target.get('start_date', 'start')}_{target.get('end_date', 'end')}_{target.get('level', '10')}.zip"
            else:
                output_path = f"data/lobster_task_{args.id}.zip"
                
        os.makedirs(os.path.dirname(output_path) or ".", exist_ok=True)
        success = download_request(token, args.id, output_path)
        if not success:
            sys.exit(1)
    else:
        print("Error: Please specify a task ID to download with --id, or use --list to see your available requests.")

if __name__ == "__main__":
    main()
