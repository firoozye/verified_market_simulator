#!/usr/bin/env python3
"""Batch request submitter for LOBSTER NASDAQ order book data.

Automates requests for the curated 36-stock US equities universe across
sectors and tick-size regimes at Level 10 depth.

Usage:
  # Check existing archives and dry-run request queue
  python3 scripts/batch_request_lobster.py --dry-run

  # Submit requests for mega-cap and semiconductor clusters (H1 2026)
  python3 scripts/batch_request_lobster.py --clusters tech,semis \
      --start 2026-01-01 --end 2026-06-30 --level 10

  # Submit request for all 36 equities
  python3 scripts/batch_request_lobster.py --all --start 2026-01-01 --end 2026-06-30
"""

import argparse
import datetime
import json
import os
import re
import sys
from pathlib import Path

import requests
from bs4 import BeautifulSoup

VMS_DIR = Path(__file__).resolve().parent.parent

EQUITY_UNIVERSE = {
    "tech": ["AAPL", "MSFT", "GOOG", "AMZN", "META", "TSLA", "ORCL", "CSCO"],
    "semis": ["NVDA", "AMD", "AVGO", "QCOM", "MU", "INTC", "TXN"],
    "financials": ["JPM", "GS", "MS", "BAC", "WFC", "C"],
    "healthcare": ["LLY", "UNH", "ABBV", "PFE", "BMY", "MRK", "JNJ"],
    "consumer": ["COST", "HD", "NKE", "WMT", "KO", "PEP"],
    "industrials_energy": ["CAT", "CVX", "XOM", "GE", "F"],
}


def load_lobster_credentials():
    """Retrieve LOBSTER credentials from environment or ~/.bash_secrets."""
    email = os.environ.get("LOBSTER_USER")
    pwd = os.environ.get("LOBSTER_PWD")

    if email and pwd:
        return email.strip(), pwd.strip()

    sec_file = Path.home() / ".bash_secrets"
    if sec_file.exists():
        for raw_line in sec_file.read_text().splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            if line.startswith("export "):
                line = line[len("export ") :].strip()
            key, val = line.split("=", 1)
            key = key.strip()
            # Strip inline comments only if unquoted, then surrounding quotes/whitespace
            val = val.strip().strip("\"'")
            if key == "LOBSTER_USER":
                email = val
            elif key == "LOBSTER_PWD":
                pwd = val

    if not email or not pwd:
        sys.exit(
            "Error: LOBSTER_USER and LOBSTER_PWD not found in environment or "
            "~/.bash_secrets."
        )
    return email, pwd


def login_lobster(email, password):
    """Authenticate with php.lobsterdata.com and return persistent session."""
    session = requests.Session()
    session.headers.update(
        {
            "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
            "(KHTML, like Gecko)"
        }
    )

    signin_url = "https://php.lobsterdata.com/SignIn.php"
    login_url = "https://php.lobsterdata.com/login.php"
    payload = {"login": email, "pwd": password, "sign in": "sign in"}

    try:
        session.get(signin_url, timeout=60)
        resp = session.post(login_url, data=payload, timeout=60)
    except Exception as e:
        sys.exit(f"Network error connecting to LOBSTER: {e}")

    if "SignIn.php" in resp.url or resp.status_code != 200:
        sys.exit(
            "Error: Login failed. LOBSTER returned Status 401 or redirected to SignIn."
        )
    return session


def get_existing_archives(session):
    """Fetch list of already requested and available archives."""
    url = "https://php.lobsterdata.com/data_archive.php"
    resp = session.get(url, timeout=60)
    soup = BeautifulSoup(resp.text, "html.parser")

    archives = []
    tables = soup.find_all("table")
    if not tables:
        return archives

    for row in tables[0].find_all("tr")[1:]:
        cols = [c.text.strip() for c in row.find_all("td")]
        if len(cols) >= 5:
            sym = cols[0].upper()
            start = cols[2] if len(cols) >= 6 else cols[1]
            end = cols[3] if len(cols) >= 6 else cols[2]
            lvl = cols[4] if len(cols) >= 6 else cols[3]
            archives.append(
                {"symbol": sym, "start_date": start, "end_date": end, "level": lvl}
            )
    return archives


def submit_request(session, symbol, start_date, end_date, level):
    """Submit asynchronous order book reconstruction task on LOBSTER server."""
    req_url = "https://php.lobsterdata.com/requestdata.php"
    resp = session.get(req_url, timeout=60)
    soup = BeautifulSoup(resp.text, "html.parser")

    target_form = None
    for form in soup.find_all("form"):
        if "addtask.php" in form.get("action", ""):
            target_form = form
            break

    if not target_form:
        print(f"  [{symbol}] Error: addtask.php form not found.")
        return False

    payload = {}
    for inp in target_form.find_all(["input", "select"]):
        name = inp.get("name")
        if name:
            payload[name] = inp.get("value", "")

    payload["stock1"] = symbol
    payload["startdate1"] = start_date
    payload["enddate1"] = end_date
    payload["level1"] = str(level)
    payload["preopen1"] = "1"

    submit_url = "https://php.lobsterdata.com/addtask.php"
    headers = {"x-requested-with": "XMLHttpRequest"}

    failure_re = re.compile(
        r"\b(error|limit|exceeded|maximum|full|unauthorized)\b", re.IGNORECASE
    )

    try:
        sub_resp = session.post(submit_url, data=payload, headers=headers, timeout=60)
        if sub_resp.status_code == 200:
            resp_soup = BeautifulSoup(sub_resp.text, "html.parser")
            for tag in resp_soup(["script", "style"]):
                tag.decompose()
            visible_txt = " ".join(resp_soup.get_text(" ", strip=True).split())
            resp_snippet = visible_txt[:200]
            if failure_re.search(visible_txt):
                print(
                    f"  [{symbol:6s}] WARNING: Server returned rejection indicator "
                    f"(HTTP 200): {resp_snippet}"
                )
                return False
            print(
                f"  [{symbol:6s}] Successfully queued: {start_date} -> {end_date} "
                f"(Level {level}) | resp={resp_snippet!r}"
            )
            return True
        else:
            resp_snippet = sub_resp.text.strip().replace("\n", " ")[:200]
            print(
                f"  [{symbol:6s}] Failed to queue (HTTP {sub_resp.status_code}) | "
                f"resp={resp_snippet!r}"
            )
            return False
    except Exception as e:
        print(f"  [{symbol:6s}] Error during submission: {e}")
        return False


def main():
    parser = argparse.ArgumentParser(
        description="Batch submit LOBSTER order book requests."
    )
    parser.add_argument(
        "--start",
        default="2026-01-01",
        help="Start date YYYY-MM-DD (default: 2026-01-01)",
    )
    parser.add_argument(
        "--end", default="2026-06-30", help="End date YYYY-MM-DD (default: 2026-06-30)"
    )
    parser.add_argument(
        "--level", type=int, default=10, help="Order book depth level (default: 10)"
    )
    parser.add_argument(
        "--clusters",
        type=str,
        help="Comma-separated clusters: "
        "tech,semis,financials,healthcare,consumer,industrials_energy",
    )
    parser.add_argument(
        "--symbols", type=str, help="Comma-separated explicit ticker symbols"
    )
    parser.add_argument(
        "--all", action="store_true", help="Request all 36 equities across all clusters"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Only inspect existing archives and display queue list",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Submit even if local .7z archive already exists in data/archives",
    )

    args = parser.parse_args()

    # Resolve target symbols
    if args.symbols:
        targets = [s.strip().upper() for s in args.symbols.split(",")]
    elif args.all:
        targets = []
        for sym_list in EQUITY_UNIVERSE.values():
            targets.extend(sym_list)
    elif args.clusters:
        targets = []
        for c in args.clusters.split(","):
            c = c.strip().lower()
            if c in EQUITY_UNIVERSE:
                targets.extend(EQUITY_UNIVERSE[c])
            else:
                print(
                    f"Warning: Unknown cluster '{c}'. Available: "
                    f"{list(EQUITY_UNIVERSE.keys())}"
                )
    else:
        # Default to tech and semis as initial batch
        targets = EQUITY_UNIVERSE["tech"] + EQUITY_UNIVERSE["semis"]

    email, pwd = load_lobster_credentials()
    session = login_lobster(email, pwd)
    existing = get_existing_archives(session)
    archives_dir = VMS_DIR / "data" / "archives"

    print("\n--- LOBSTER Batch Request Submitter ---")
    print(
        f"Universe size: {len(targets)} symbols | Depth: Level {args.level} | "
        f"Window: {args.start} to {args.end}"
    )
    print(f"Active Archives in Account: {len(existing)}\n")

    queued = []
    skipped = []

    for sym in targets:
        local_archive = archives_dir / f"{sym}_{args.start}_{args.end}_{args.level}.7z"
        if not args.force and local_archive.exists():
            print(
                f"  [{sym:6s}] Local archive already exists at {local_archive.name}. "
                "Skipping submission."
            )
            skipped.append(sym)
            continue

        # Check if identical request exists on portal
        already_present = any(
            e["symbol"] == sym
            and e["start_date"] == args.start
            and e["end_date"] == args.end
            and str(e["level"]) == str(args.level)
            for e in existing
        )
        if already_present:
            print(
                f"  [{sym:6s}] Already available in LOBSTER archive. Skipping "
                "submission."
            )
            skipped.append(sym)
            continue

        if args.dry_run:
            print(
                f"  [DRY-RUN] Would submit request for {sym:6s} ({args.start} -> "
                f"{args.end}, Level {args.level})"
            )
            queued.append(sym)
        else:
            success = submit_request(session, sym, args.start, args.end, args.level)
            if success:
                queued.append(sym)

    # Save manifest
    meta_dir = VMS_DIR / "data" / "metadata"
    meta_dir.mkdir(parents=True, exist_ok=True)
    now_utc = datetime.datetime.now(datetime.timezone.utc)
    manifest_path = (
        meta_dir / f"lobster_batch_requests_{now_utc.strftime('%Y%m%d_%H%M%S')}.json"
    )
    manifest = {
        "timestamp_utc": now_utc.isoformat(),
        "start_date": args.start,
        "end_date": args.end,
        "level": args.level,
        "symbols_requested": queued,
        "symbols_skipped": skipped,
        "dry_run": args.dry_run,
    }
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2)

    print(f"\nManifest recorded at {manifest_path}")
    print(f"Summary: {len(queued)} queued, {len(skipped)} already available.")


if __name__ == "__main__":
    main()
