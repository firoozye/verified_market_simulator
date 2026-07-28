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

def submit_request(session, symbol, start_date, end_date, level):
    url = "https://php.lobsterdata.com/requestdata.php"
    
    # Fetch requestdata.php to capture any form defaults and headers
    response = session.get(url)
    soup = BeautifulSoup(response.text, "html.parser")
    
    # Find the data request form (action is addtask.php)
    target_form = None
    for form in soup.find_all("form"):
        if "addtask.php" in form.get("action", ""):
            target_form = form
            break
            
    if not target_form:
        print("Error: Could not locate the addtask.php request form in requestdata.php.")
        return False
        
    # Build payload using form defaults
    payload = {}
    for inp in target_form.find_all(["input", "select"]):
        name = inp.get("name")
        if not name:
            continue
            
        value = inp.get("value", "")
        # Set defaults if present, but we will override stock and dates
        payload[name] = value
        
    # Set our target request parameters
    payload["stock1"] = symbol
    payload["startdate1"] = start_date
    payload["enddate1"] = end_date
    payload["level1"] = str(level)
    # Checkbox preopen1 default (include pre-market/post-market data)
    # In LOBSTER, preopen1 is usually included by default or set to '1'
    payload["preopen1"] = "1"
    
    # Submit the form to addtask.php
    submit_url = "https://php.lobsterdata.com/addtask.php"
    headers = {
        "x-requested-with": "XMLHttpRequest"
    }
    
    print(f"Submitting request for {symbol} ({start_date} to {end_date}, Level {level})...")
    submit_response = session.post(submit_url, data=payload, headers=headers)
    
    if submit_response.status_code == 200:
        print(f"Request for {symbol} submitted successfully.")
        return True
    else:
        print(f"Error submitting request for {symbol}: Status {submit_response.status_code}")
        print("Server response:", submit_response.text[:200])
        return False

def main():
    parser = argparse.ArgumentParser(description="Submit new data requests to php.lobsterdata.com")
    parser.add_argument("symbols", nargs="+", help="One or more ticker symbols (e.g. META NVDA GOOG ORCL)")
    parser.add_argument("--start-date", default="2026-03-01", help="Start date in YYYY-MM-DD format (default: 2026-03-01)")
    parser.add_argument("--end-date", default="2026-07-01", help="End date in YYYY-MM-DD format (default: 2026-07-01)")
    parser.add_argument("--level", type=int, default=10, help="Order book levels (default: 10)")
    
    args = parser.parse_args()
    
    # Retrieve credentials from environment
    email = os.getenv("LOBSTER_USER")
    password = os.getenv("LOBSTER_PWD")
    
    if not email or not password:
        print("Error: LOBSTER_USER and LOBSTER_PWD environment variables must be set.")
        print("Please export them in your shell or define them in your ~/.bash_secrets file.")
        sys.exit(1)
        
    session = login_lobster(email, password)
    
    success_count = 0
    for symbol in args.symbols:
        # Clean ticker name (uppercase)
        clean_symbol = symbol.upper().strip()
        success = submit_request(session, clean_symbol, args.start_date, args.end_date, args.level)
        if success:
            success_count += 1
            
    print(f"\nFinished. Successfully submitted {success_count} / {len(args.symbols)} requests.")
    print("LOBSTER will compile these datasets server-side. Once ready, they will appear in your archive.")
    print("You can check their progress and download them using: python scripts/download_lobster.py --list")

if __name__ == "__main__":
    main()
