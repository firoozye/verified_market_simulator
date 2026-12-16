#!/usr/bin/env python3
"""Batch downloader and cost estimator for CME Globex futures using Databento.

Downloads historical order book data (MBP-10, MBP-1, or MBO) for the CME
futures universe identified in futures_universe.txt.

Usage:
  # 1. Pre-flight check (cost and record count only, no downloads)
  python3 scripts/download_cme_universe.py --year 2026 --cost-only

  # 2. Download core rates and equities for 2026 in MBP-10
  python3 scripts/download_cme_universe.py --year 2026 --clusters rates,equities \
      --schema mbp-10 --yes

  # 3. Download full L3 MBO for a specific benchmark contract
  python3 scripts/download_cme_universe.py --symbols SR3.c.0,ZN.c.0 \
      --start 2026-01-01 --end 2026-11-14 --schema mbo
"""

import argparse
import datetime
import json
import os
import sys
from pathlib import Path

# Mapping of internal generic root symbols to Databento CME Globex root conventions
CME_ROOT_MAP = {
    # Rates and US Treasuries (CBOT / CME)
    "ZT": "ZT",
    "ZF": "ZF",
    "ZN": "ZN",
    "TN": "TN",
    "ZB": "ZB",
    "UB": "UB",
    "SR3": "SR3",
    "ZQ": "ZQ",
    # Equities (CME / CBOT)
    "ES": "ES",
    "NQ": "NQ",
    "YM": "YM",
    "RTY": "RTY",
    "EMD": "EMD",
    "NIY": "NIY",
    "NKD": "NKD",
    # FX (CME Globex raw prefixes)
    "E6": "6E",
    "B6": "6B",
    "J6": "6J",
    "C6": "6C",
    "A6": "6A",
    "S6": "6S",
    "M6": "6M",
    "N6": "6N",
    # Energy (NYMEX)
    "CL": "CL",
    "HO": "HO",
    "RB": "RB",
    "NG": "NG",
    # Metals (COMEX / NYMEX)
    "GC": "GC",
    "SI": "SI",
    "HG": "HG",
    "PL": "PL",
    "PA": "PA",
    # Agriculture (CBOT)
    "ZC": "ZC",
    "ZS": "ZS",
    "ZW": "ZW",
    "ZL": "ZL",
    "ZM": "ZM",
}

# Clustered universe definition based on futures_universe.txt strip requirements
UNIVERSE_CLUSTERS = {
    "rates": {
        "ZT": [0],
        "ZF": [0],
        "ZN": [0],
        "TN": [0],
        "ZB": [0],
        "UB": [0],
        # SOFR strip: #1 through #15 as specified in futures_universe.txt
        "SR3": [0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14],
        "ZQ": [0, 2],
    },
    "equities": {
        "ES": [0],
        "NQ": [0],
        "YM": [0],
        "RTY": [0],
        "EMD": [0],
        "NIY": [0],
        "NKD": [0],
    },
    "fx": {
        "E6": [0],
        "B6": [0],
        "J6": [0],
        "C6": [0],
        "A6": [0],
        "S6": [0],
        "M6": [0],
        "N6": [0],
    },
    "energy": {
        "CL": [0, 1, 2, 3, 4, 5],
        "HO": [0, 1, 2, 3, 4, 5],
        "RB": [0, 1, 2, 3, 4, 5],
        "NG": [0],
    },
    "metals": {"GC": [0, 1, 2, 3], "SI": [0, 1, 2, 3], "HG": [0], "PL": [0], "PA": [0]},
    "agriculture": {"ZC": [0, 1, 2, 3, 4], "ZS": [0, 1, 2, 3], "ZW": [0, 1, 2, 3, 4]},
}


def load_api_key():
    """Retrieve Databento API key from env or ~/.bash_secrets."""
    key = os.environ.get("DATABENTO_API_KEY")
    if key:
        return key.strip()
    secrets_path = Path.home() / ".bash_secrets"
    if secrets_path.exists():
        for line in secrets_path.read_text().splitlines():
            if "DATABENTO_API_KEY" in line and "=" in line:
                return line.split("=", 1)[1].strip("\"' ")
    return ""


def resolve_symbols(cluster_names=None, specific_symbols=None):
    """Build list of continuous Databento symbols from clusters or specific symbols."""
    if specific_symbols:
        return [(s, "custom", s.split(".")[0]) for s in specific_symbols]

    target_clusters = cluster_names or list(UNIVERSE_CLUSTERS.keys())
    symbols = []
    for cluster in target_clusters:
        if cluster not in UNIVERSE_CLUSTERS:
            continue
        for root, strip_indices in UNIVERSE_CLUSTERS[cluster].items():
            db_root = CME_ROOT_MAP.get(root, root)
            for idx in strip_indices:
                sym = f"{db_root}.c.{idx}"
                symbols.append((sym, cluster, root))
    return symbols


def estimate_costs(client, dataset, symbol_entries, schema, start_date, end_date):
    """Query the metadata API to estimate cost and message counts, in batches."""
    print(
        f"\n--- Estimating Databento Cost for {len(symbol_entries)} contracts "
        f"({start_date} to {end_date}) ---"
    )
    print(f"Dataset: {dataset} | Schema: {schema}\n")

    total_cost = 0.0
    results = []

    # Group by cluster
    clusters = {}
    for sym, cluster, root in symbol_entries:
        clusters.setdefault(cluster, []).append((sym, root))

    for cluster, items in clusters.items():
        sym_list = [s for s, r in items]
        try:
            batch_cost = client.metadata.get_cost(
                dataset=dataset,
                schema=schema,
                symbols=sym_list,
                stype_in="continuous",
                start=start_date,
                end=end_date,
            )
            total_cost += batch_cost
            print(
                f"  Cluster [{cluster:11s}] ({len(sym_list)} contracts) -> Total "
                f"Cost: ${batch_cost:7.2f}"
            )
            for s, r in items:
                results.append(
                    {
                        "symbol": s,
                        "cluster": cluster,
                        "root": r,
                        "cluster_cost": batch_cost,
                    }
                )
        except Exception as e:
            print(f"  Cluster [{cluster:11s}] -> Error querying metadata: {e}")
            results.append({"cluster": cluster, "error": str(e)})

    print("-" * 65)
    print(f"Total Estimated Cost: ${total_cost:,.2f}")
    print("-" * 65)
    return total_cost, results


def download_dataset(
    client, dataset, symbol_entries, schema, start_date, end_date, base_dir, year
):
    """Download historical DBN files into structured directory hierarchy."""
    raw_dir = Path(base_dir) / "raw" / str(year)
    raw_dir.mkdir(parents=True, exist_ok=True)

    print(f"\n--- Downloading {len(symbol_entries)} contracts to {raw_dir} ---")
    for sym, cluster, root in symbol_entries:
        target_dir = raw_dir / cluster / root
        target_dir.mkdir(parents=True, exist_ok=True)
        filename = f"{sym}_{start_date}_{end_date}.{schema}.dbn.zst"
        output_path = target_dir / filename

        if output_path.exists():
            print(
                f"  [Skipping] {sym} already exists at {output_path} "
                f"({output_path.stat().st_size} bytes)"
            )
            continue

        print(f"  [Downloading] {sym} -> {output_path}...")
        try:
            data = client.timeseries.get_range(
                dataset=dataset,
                schema=schema,
                symbols=sym,
                stype_in="continuous",
                start=start_date,
                end=end_date,
            )
            data.to_file(str(output_path))
            print(f"  [Complete] {sym} ({output_path.stat().st_size:,} bytes)")
        except Exception as e:
            print(f"  [Error] Failed to download {sym}: {e}")


def main():
    parser = argparse.ArgumentParser(
        description="Download and organize CME futures data from Databento."
    )
    parser.add_argument(
        "--year", type=int, default=2026, help="Target year (default: 2026)"
    )
    parser.add_argument("--start", type=str, help="Explicit start date YYYY-MM-DD")
    parser.add_argument("--end", type=str, help="Explicit end date YYYY-MM-DD")
    parser.add_argument(
        "--clusters",
        type=str,
        default="rates,equities",
        help="Comma-separated clusters: "
        "rates,equities,fx,energy,metals,agriculture,all (default: rates,equities)",
    )
    parser.add_argument(
        "--symbols",
        type=str,
        help="Comma-separated specific symbols (e.g. ZN.c.0,SR3.c.0)",
    )
    parser.add_argument(
        "--schema",
        choices=["mbp-10", "mbp-1", "mbo", "tbbo"],
        default="mbp-10",
        help="Data schema (default: mbp-10)",
    )
    parser.add_argument(
        "--dataset",
        default="GLBX.MDP3",
        help="Databento dataset ID (default: GLBX.MDP3)",
    )
    parser.add_argument(
        "--base-dir", default="data/cme", help="Base directory for data storage"
    )
    parser.add_argument(
        "--cost-only",
        action="store_true",
        help="Only run pre-flight cost and record check",
    )
    parser.add_argument(
        "--yes", action="store_true", help="Confirm download without interactive prompt"
    )

    args = parser.parse_args()

    # Determine date range
    if args.start and args.end:
        start_date, end_date = args.start, args.end
    else:
        start_date = f"{args.year}-01-01"
        today = datetime.date.today().isoformat()
        end_date = min(f"{args.year}-12-31", today)

    # Resolve target symbols
    if args.symbols:
        symbol_entries = resolve_symbols(specific_symbols=args.symbols.split(","))
    elif args.clusters == "all":
        symbol_entries = resolve_symbols(list(UNIVERSE_CLUSTERS.keys()))
    else:
        cluster_list = [c.strip() for c in args.clusters.split(",")]
        symbol_entries = resolve_symbols(cluster_list)

    api_key = load_api_key()
    if not api_key:
        sys.exit(
            "Error: DATABENTO_API_KEY not found in environment or ~/.bash_secrets."
        )

    try:
        import databento as db
    except ImportError:
        sys.exit(
            "Error: databento Python SDK is not installed in the active environment."
        )

    client = db.Historical(key=api_key)

    # Step 1: Pre-flight cost estimation
    total_cost, results = estimate_costs(
        client, args.dataset, symbol_entries, args.schema, start_date, end_date
    )

    # Save cost report manifest
    meta_dir = Path(args.base_dir) / "metadata"
    meta_dir.mkdir(parents=True, exist_ok=True)
    manifest_file = meta_dir / f"cost_estimate_{args.year}_{args.schema}.json"
    with open(manifest_file, "w") as f:
        json.dump(
            {
                "year": args.year,
                "schema": args.schema,
                "total_cost": total_cost,
                "items": results,
            },
            f,
            indent=2,
        )
    print(f"\nManifest saved to {manifest_file}")

    if args.cost_only:
        print("\nPre-flight cost check complete. Exiting (--cost-only specified).")
        return

    if not args.yes:
        confirm = input(
            f"\nProceed with download totaling estimated ${total_cost:.2f}? [y/N]: "
        )
        if confirm.lower() != "y":
            print("Download aborted.")
            return

    # Step 2: Ingestion
    download_dataset(
        client,
        args.dataset,
        symbol_entries,
        args.schema,
        start_date,
        end_date,
        args.base_dir,
        args.year,
    )


if __name__ == "__main__":
    main()
