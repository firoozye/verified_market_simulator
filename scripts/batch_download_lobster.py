#!/usr/bin/env python3
"""Batch downloader and provenance verifier for LOBSTER NASDAQ archives.

Queries php.lobsterdata.com/data_archive.php, downloads ready .7z archives via
chunked streaming with on-the-fly SHA-256 hashing, verifies archive magic bytes
and `/usr/bin/7za t` integrity, and atomically records provenance metadata.
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import requests
from bs4 import BeautifulSoup

VMS_DIR = Path(__file__).resolve().parent.parent
SEVENZIP_BIN = "/usr/bin/7za"
SEVENZIP_MAGIC = b"7z\xbc\xaf\x27\x1c"
MIN_FREE_BYTES = 30 * 1024 * 1024 * 1024  # 30 GB safety floor
ARCHIVE_NAME_RE = re.compile(
    r"^([A-Z0-9._-]+)_(\d{4}-\d{2}-\d{2})_(\d{4}-\d{2}-\d{2})_(\d+)\.7z$"
)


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


def login_lobster(email: str, password: str) -> requests.Session:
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
    except Exception as exc:
        sys.exit(f"Network error connecting to LOBSTER: {exc}")

    if "SignIn.php" in resp.url or resp.status_code != 200:
        sys.exit(
            "Error: Login failed. LOBSTER returned unauthorized status or redirected "
            "to SignIn."
        )
    return session


def fetch_portal_archives(session: requests.Session):
    """Parse data_archive.php Table 0 into ready archives and in-progress rows."""
    url = "https://php.lobsterdata.com/data_archive.php"
    resp = session.get(url, timeout=60)
    resp.raise_for_status()
    soup = BeautifulSoup(resp.text, "html.parser")

    tables = soup.find_all("table")
    if not tables:
        return [], []

    ready = []
    pending = []
    for row in tables[0].find_all("tr")[1:]:
        cols = [c.get_text(" ", strip=True) for c in row.find_all("td")]
        if len(cols) < 5:
            continue

        symbol = cols[0].upper()
        if len(cols) >= 6:
            start_date = cols[2]
            end_date = cols[3]
            level = cols[4]
            size_str = cols[5]
        else:
            start_date = cols[1]
            end_date = cols[2]
            level = cols[3]
            size_str = cols[4]

        uncompressed_mb = None
        try:
            uncompressed_mb = int(size_str.replace(",", ""))
        except ValueError:
            pass

        download_link = None
        for anchor in row.find_all("a", href=True):
            href = anchor["href"]
            if "download.php" in href:
                download_link = (
                    href
                    if href.startswith("http")
                    else "https://php.lobsterdata.com/" + href.lstrip("/")
                )
                break

        entry = {
            "symbol": symbol,
            "start_date": start_date,
            "end_date": end_date,
            "level": str(level),
            "uncompressed_mb_reported": uncompressed_mb,
            "url": download_link,
            "id": None,
        }

        if download_link:
            parsed = urlparse(download_link)
            qs = parse_qs(parsed.query)
            if "id" in qs and qs["id"]:
                entry["id"] = qs["id"][0]
            ready.append(entry)
        else:
            pending.append(entry)

    return ready, pending


def load_manifest(manifest_path: Path) -> dict:
    """Load provenance manifest JSON if it exists, otherwise initialize skeleton."""
    if manifest_path.exists():
        with open(manifest_path, "r") as f:
            data = json.load(f)
        if "archives" in data and isinstance(data["archives"], dict):
            return data
    return {
        "schema_version": 1,
        "updated_at_utc": None,
        "archives": {},
    }


def save_manifest_atomic(manifest_path: Path, data: dict):
    """Write provenance manifest atomically via temp file + os.replace."""
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    data["updated_at_utc"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    tmp_path = manifest_path.with_suffix(".json.tmp")
    with open(tmp_path, "w") as f:
        json.dump(data, f, indent=2, sort_keys=True)
        f.write("\n")
    os.replace(tmp_path, manifest_path)


def verify_sevenzip(archive_path: Path) -> bool:
    """Run `/usr/bin/7za t` to confirm archive integrity."""
    if not Path(SEVENZIP_BIN).exists():
        raise FileNotFoundError(f"Required 7za binary not found at {SEVENZIP_BIN}")
    res = subprocess.run(
        [SEVENZIP_BIN, "t", str(archive_path)], capture_output=True, text=True
    )
    if res.returncode != 0:
        print(
            f"  [FAIL] 7za test failed for {archive_path.name}: "
            f"{res.stderr.strip() or res.stdout.strip()[-300:]}"
        )
        return False
    return True


def compute_sha256_and_magic(archive_path: Path) -> tuple[str, int, bool]:
    """Compute SHA-256, file size, and check 7z header magic on an existing file."""
    h = hashlib.sha256()
    size = 0
    header = b""
    with open(archive_path, "rb") as f:
        while True:
            chunk = f.read(4 * 1024 * 1024)
            if not chunk:
                break
            if len(header) < len(SEVENZIP_MAGIC):
                header += chunk[: len(SEVENZIP_MAGIC) - len(header)]
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size, header.startswith(SEVENZIP_MAGIC)


def is_already_verified(manifest: dict, key: str, target_path: Path) -> bool:
    """Check whether local file exists and matches verified provenance record."""
    if not target_path.exists():
        return False
    rec = manifest.get("archives", {}).get(key)
    if not rec:
        return False
    if not (rec.get("integrity_verified") and rec.get("sevenzip_test_passed")):
        return False
    return target_path.stat().st_size == rec.get("size_bytes")


def record_key(symbol: str, start_date: str, end_date: str, level: str) -> str:
    return f"{symbol}_{start_date}_{end_date}_{level}"


def check_disk_space(target_dir: Path):
    """Abort safely if available disk space drops below safety threshold."""
    target_dir.mkdir(parents=True, exist_ok=True)
    usage = shutil.disk_usage(target_dir)
    if usage.free < MIN_FREE_BYTES:
        free_gb = usage.free / (1024**3)
        sys.exit(
            f"Aborting: Available space {free_gb:.2f} GB is below 30.00 GB safety "
            f"threshold in {target_dir}."
        )


def download_and_verify_archive(
    session: requests.Session, item: dict, archives_dir: Path
) -> dict | None:
    """Stream archive to .part file, verify magic/length/7za, atomically rename."""
    check_disk_space(archives_dir)
    sym = item["symbol"]
    start = item["start_date"]
    end = item["end_date"]
    level = item["level"]
    target_path = archives_dir / f"{sym}_{start}_{end}_{level}.7z"
    part_path = archives_dir / f"{sym}_{start}_{end}_{level}.7z.part"

    print(f"  [{sym:6s}] Streaming archive ID {item['id']} -> {target_path.name} ...")
    try:
        resp = session.get(item["url"], stream=True, timeout=(30, 300))
    except Exception as exc:
        print(f"  [{sym:6s}] Network error during download: {exc}")
        return None

    if resp.status_code != 200:
        print(
            f"  [{sym:6s}] HTTP {resp.status_code} downloading archive ID {item['id']}"
        )
        return None

    expected_len = None
    cl_hdr = resp.headers.get("content-length")
    if cl_hdr and cl_hdr.isdigit():
        expected_len = int(cl_hdr)

    hasher = hashlib.sha256()
    downloaded = 0
    header = b""
    chunk_size = 4 * 1024 * 1024

    try:
        with open(part_path, "wb") as f:
            for chunk in resp.iter_content(chunk_size=chunk_size):
                if not chunk:
                    continue
                if len(header) < len(SEVENZIP_MAGIC):
                    header += chunk[: len(SEVENZIP_MAGIC) - len(header)]
                f.write(chunk)
                hasher.update(chunk)
                downloaded += len(chunk)
    except Exception as exc:
        print(f"  [{sym:6s}] Stream error: {exc}")
        return None

    if downloaded <= 1024:
        print(
            f"  [{sym:6s}] Downloaded payload too small ({downloaded} B). Leaving "
            ".part for inspection."
        )
        return None
    if expected_len and downloaded != expected_len:
        print(
            f"  [{sym:6s}] Size mismatch: got {downloaded} B, expected "
            f"{expected_len} B."
        )
        return None
    if not header.startswith(SEVENZIP_MAGIC):
        print(
            f"  [{sym:6s}] Invalid 7z magic header ({header!r}). Expected binary "
            ".7z, not HTML error."
        )
        return None

    os.replace(part_path, target_path)

    if not verify_sevenzip(target_path):
        return None

    sha256_hex = hasher.hexdigest()
    now_utc = datetime.datetime.now(datetime.timezone.utc).isoformat()
    print(
        f"  [{sym:6s}] Verified OK: {downloaded / (1024**2):.1f} MB | "
        f"sha256={sha256_hex[:16]}..."
    )
    return {
        "symbol": sym,
        "archive_id": item["id"],
        "start_date": start,
        "end_date": end,
        "level": str(level),
        "uncompressed_mb_reported": item["uncompressed_mb_reported"],
        "archive_path": str(target_path),
        "size_bytes": downloaded,
        "sha256": sha256_hex,
        "downloaded_at_utc": now_utc,
        "sevenzip_test_passed": True,
        "integrity_verified": True,
    }


def backfill_local_archives(
    archives_dir: Path,
    manifest: dict,
    manifest_path: Path,
    symbols_filter: set[str] | None,
    start_date: str,
    end_date: str,
    level: str,
    portal_ready: list[dict],
):
    """Scan local .7z archives, run 7za t + SHA-256 for unverified entries."""
    portal_by_key = {
        record_key(p["symbol"], p["start_date"], p["end_date"], p["level"]): p
        for p in portal_ready
    }

    local_files = sorted(archives_dir.glob("*.7z"))
    matched = 0
    verified_now = 0
    skipped = 0
    failed = 0

    for fpath in local_files:
        m = ARCHIVE_NAME_RE.match(fpath.name)
        if not m:
            continue
        sym, f_start, f_end, f_lvl = m.groups()
        if symbols_filter and sym not in symbols_filter:
            continue
        if f_start != start_date or f_end != end_date or f_lvl != str(level):
            continue

        matched += 1
        key = record_key(sym, f_start, f_end, f_lvl)
        if is_already_verified(manifest, key, fpath):
            # Enrich archive_id/uncompressed_mb if missing and portal metadata available
            rec = manifest["archives"][key]
            p_info = portal_by_key.get(key)
            if p_info and (
                rec.get("archive_id") is None
                or rec.get("uncompressed_mb_reported") is None
            ):
                rec["archive_id"] = p_info.get("id")
                rec["uncompressed_mb_reported"] = p_info.get("uncompressed_mb_reported")
                save_manifest_atomic(manifest_path, manifest)
            skipped += 1
            continue

        print(f"  [{sym:6s}] Backfilling local integrity & SHA-256: {fpath.name} ...")
        sha256_hex, size_bytes, magic_ok = compute_sha256_and_magic(fpath)
        if not magic_ok or size_bytes <= 1024:
            print(
                f"  [{sym:6s}] Failed magic/size check (size={size_bytes}, "
                f"magic_ok={magic_ok})."
            )
            failed += 1
            continue
        if not verify_sevenzip(fpath):
            failed += 1
            continue

        p_info = portal_by_key.get(key, {})
        mtime_iso = datetime.datetime.fromtimestamp(
            fpath.stat().st_mtime, tz=datetime.timezone.utc
        ).isoformat()
        manifest["archives"][key] = {
            "symbol": sym,
            "archive_id": p_info.get("id"),
            "start_date": f_start,
            "end_date": f_end,
            "level": str(f_lvl),
            "uncompressed_mb_reported": p_info.get("uncompressed_mb_reported"),
            "archive_path": str(fpath),
            "size_bytes": size_bytes,
            "sha256": sha256_hex,
            "downloaded_at_utc": mtime_iso,
            "sevenzip_test_passed": True,
            "integrity_verified": True,
        }
        save_manifest_atomic(manifest_path, manifest)
        verified_now += 1
        print(
            f"  [{sym:6s}] Recorded: {size_bytes / (1024**2):.1f} MB | "
            f"sha256={sha256_hex[:16]}..."
        )

    print(
        f"\nBackfill summary ({start_date} -> {end_date}, L{level}): "
        f"{matched} matched, {verified_now} newly verified, {skipped} already "
        f"verified, {failed} failed."
    )
    if failed:
        sys.exit(1)


def main():
    parser = argparse.ArgumentParser(
        description="Download and SHA-256 verify LOBSTER .7z archives."
    )
    parser.add_argument(
        "--symbols",
        type=str,
        help="Comma-separated ticker filter (default: all matching window/level)",
    )
    parser.add_argument(
        "--start",
        default="2026-03-01",
        help="Start date YYYY-MM-DD (default: 2026-03-01)",
    )
    parser.add_argument(
        "--end", default="2026-06-30", help="End date YYYY-MM-DD (default: 2026-06-30)"
    )
    parser.add_argument(
        "--level", default="10", help="Order book depth level (default: 10)"
    )
    parser.add_argument(
        "--archives-dir",
        type=Path,
        default=VMS_DIR / "data" / "archives",
        help="Destination directory for .7z archives",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=VMS_DIR / "data" / "metadata" / "lobster_archives_provenance.json",
        help="Provenance JSON manifest path",
    )
    parser.add_argument(
        "--status-only",
        action="store_true",
        help="Print ready/pending/verified counts and exit",
    )
    parser.add_argument(
        "--backfill-local",
        action="store_true",
        help="Verify existing local .7z archives via 7za t + SHA-256 and update "
        "manifest",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Skip LOBSTER portal lookup during --backfill-local",
    )

    args = parser.parse_args()
    symbols_filter = None
    ordered_symbols = []
    if args.symbols:
        ordered_symbols = [
            s.strip().upper() for s in args.symbols.split(",") if s.strip()
        ]
        symbols_filter = set(ordered_symbols)

    manifest = load_manifest(args.manifest)

    portal_ready = []
    portal_pending = []
    if not (args.backfill_local and args.offline):
        email, pwd = load_lobster_credentials()
        session = login_lobster(email, pwd)
        all_ready, all_pending = fetch_portal_archives(session)

        def matches(item):
            if symbols_filter and item["symbol"] not in symbols_filter:
                return False
            return (
                item["start_date"] == args.start
                and item["end_date"] == args.end
                and str(item["level"]) == str(args.level)
            )

        portal_ready = [x for x in all_ready if matches(x)]
        portal_pending = [x for x in all_pending if matches(x)]

    if args.backfill_local:
        print(f"--- Backfilling Local Provenance in {args.archives_dir} ---")
        backfill_local_archives(
            args.archives_dir,
            manifest,
            args.manifest,
            symbols_filter,
            args.start,
            args.end,
            str(args.level),
            portal_ready,
        )
        return

    ready_syms = {p["symbol"]: p for p in portal_ready}
    pending_syms = {p["symbol"] for p in portal_pending}

    check_list = (
        ordered_symbols if ordered_symbols else sorted(ready_syms.keys() | pending_syms)
    )
    verified_syms = []
    ready_to_download = []
    not_ready_syms = []

    for sym in check_list:
        key = record_key(sym, args.start, args.end, str(args.level))
        target_path = (
            args.archives_dir / f"{sym}_{args.start}_{args.end}_{args.level}.7z"
        )
        if is_already_verified(manifest, key, target_path):
            verified_syms.append(sym)
        elif sym in ready_syms:
            ready_to_download.append(ready_syms[sym])
        else:
            not_ready_syms.append(sym)

    print(
        f"\n--- LOBSTER Archive Sync ({args.start} -> {args.end}, Level "
        f"{args.level}) ---\n"
        f"Already verified locally : {len(verified_syms)} {verified_syms}\n"
        f"Ready on portal to fetch : {len(ready_to_download)} "
        f"{[x['symbol'] for x in ready_to_download]}\n"
        f"Not ready / pending      : {len(not_ready_syms)} {not_ready_syms}\n"
    )

    if args.status_only:
        return

    downloaded_ok = 0
    failed = 0
    for item in ready_to_download:
        record = download_and_verify_archive(session, item, args.archives_dir)
        if record:
            key = record_key(
                item["symbol"], item["start_date"], item["end_date"], item["level"]
            )
            manifest["archives"][key] = record
            save_manifest_atomic(args.manifest, manifest)
            downloaded_ok += 1
        else:
            failed += 1

    print(
        f"\nDownload run finished: {downloaded_ok} newly downloaded & verified, "
        f"{len(verified_syms)} already verified, {len(not_ready_syms)} still "
        f"pending, {failed} failed."
    )
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
