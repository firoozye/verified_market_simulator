import datetime
import os
import struct
import sys
import argparse

try:
    import databento as db
except ImportError:
    print("Error: 'databento' SDK is not installed. Please run: pip install databento")
    sys.exit(1)

def convert_to_tvms(client, dataset, symbol, date_str, output_path, stype_in):
    # Parse date
    date = datetime.datetime.strptime(date_str, "%Y-%m-%d")
    start = datetime.datetime.combine(date, datetime.time.min)
    end = datetime.datetime.combine(date, datetime.time.max)

    print(f"Fetching Databento MBP-10 data from {dataset} for {symbol} on {date_str} (stype_in={stype_in})...")
    
    # Fetch historical order book data (MBP-10)
    try:
        data = client.timeseries.get_range(
            dataset=dataset,
            schema="mbp-10",
            symbols=symbol,
            stype_in=stype_in,
            start=start.isoformat(),
            end=end.isoformat(),
        )
    except Exception as e:
        print(f"Error fetching data for {date_str}: {e}")
        return False
    
    # Get the midnight epoch timestamp in nanoseconds
    midnight_epoch = int(start.timestamp() * 1_000_000_000)

    print(f"Serializing to binary TVMS format at {output_path}...")
    
    with open(output_path, "wb") as f:
        # 1. Header (13 bytes)
        # "TVMS" magic (4 bytes), Version 1 (1 byte), Midnight Epoch (8 bytes)
        f.write(b"TVMS")
        f.write(struct.pack("=Bq", 1, midnight_epoch))

        # 2. Initial order book counts (set to 0 since we stream incremental updates from the start)
        f.write(struct.pack("=i", 0))  # num_asks
        f.write(struct.pack("=i", 0))  # num_bids

        # 3. Stream tick messages (34 bytes each)
        msg_count = 0
        
        # Iterate over order book records
        for record in data:
            # Action mappings: 'A' = Add (Submit), 'C' = Cancel, 'D' = Delete, 'F' = Fill (ExecuteVisible)
            action_char = chr(record.action) if hasattr(record, 'action') else 'A'
            event_type = (
                1 if action_char == 'A' else
                2 if action_char == 'C' else
                3 if action_char == 'D' else
                4 if action_char == 'F' else
                0
            )
            if event_type == 0:
                continue

            side_char = chr(record.side) if hasattr(record, 'side') else 'B'
            side = 1 if side_char == 'B' else -1

            time_ns = record.ts_event - midnight_epoch
            order_id = record.order_id if hasattr(record, 'order_id') else msg_count
            size = record.size
            # Databento prices are scaled by 1e9, TVMS uses price scaled by 1e4 (cents * 100)
            price = int(record.price / 100_000)

            # 34-byte message format:
            # Event type (1 byte), Side (1 byte), time_ns (8 bytes), id (8 bytes), size (8 bytes), price (8 bytes)
            f.write(struct.pack("=Bbqqqq", event_type, side, time_ns, order_id, size, price))
            msg_count += 1

    print(f"Successfully created TVMS file: {output_path} ({msg_count} records).")
    return True

def download_mbo_raw(client, dataset, symbol, date_str, output_path, stype_in, assume_yes):
    """Download one UTC day of order-by-order (MBO) records and save them unconverted as DBN.

    No TVMS file is written: the MBO-to-TVMS mapping (modifies, fills, clears, the
    start-of-day snapshot) is not implemented yet, and the MBP-10 mapping above is
    wrong for order-by-order data.
    """
    date = datetime.datetime.strptime(date_str, "%Y-%m-%d")
    start = date.strftime("%Y-%m-%d")
    end = (date + datetime.timedelta(days=1)).strftime("%Y-%m-%d")
    query = dict(dataset=dataset, schema="mbo", symbols=symbol, stype_in=stype_in, start=start, end=end)

    try:
        cost = client.metadata.get_cost(**query)
    except Exception as e:
        print(f"Error getting cost for {date_str}: {e}")
        return False
    print(f"Databento MBO, {dataset} {symbol} {start} (UTC day, stype_in={stype_in}): cost ${cost:.2f}")
    if cost > 0 and not assume_yes:
        print("Not downloading: the request is not free. Re-run with --yes to accept the cost.")
        return False

    try:
        data = client.timeseries.get_range(**query)
    except Exception as e:
        print(f"Error fetching data for {date_str}: {e}")
        return False
    data.to_file(output_path)
    print(f"Saved raw MBO records to {output_path} ({os.path.getsize(output_path)} bytes).")
    return True

def main():
    parser = argparse.ArgumentParser(description="Download Databento data: MBP-10 compiled to TVMS, or raw MBO saved as DBN")
    parser.add_argument("symbol", help="Ticker symbol (e.g. AAPL, or ES.c.0 for CME S&P 500 front month futures)")
    parser.add_argument("start_date", help="Date in YYYY-MM-DD format (or start of range)")
    parser.add_argument("--end-date", help="Optional end date in YYYY-MM-DD format for date range")
    parser.add_argument("--dataset", default="XNAS.ITCH", help="Databento dataset ID (default: XNAS.ITCH for Nasdaq equities, use GLBX.MDP3 for CME Globex futures)")
    parser.add_argument("--stype-in", default="raw_symbol", choices=["raw_symbol", "continuous", "parent", "instrument_id"], 
                        help="Input symbol type (default: raw_symbol; auto-detects 'continuous' if symbol contains '.c.' or '.n.')")
    parser.add_argument("--output-dir", default="data", help="Output directory to save files (default: 'data')")
    parser.add_argument("--schema", default="mbp-10", choices=["mbp-10", "mbo"],
                        help="mbp-10 (default): aggregated depth, compiled to TVMS. mbo: order-by-order records, saved unconverted as .mbo.dbn.zst")
    parser.add_argument("--yes", action="store_true", help="With --schema mbo: download even if Databento reports a non-zero cost")
    
    args = parser.parse_args()
    
    api_key = os.getenv("DATABENTO_API_KEY")
    if not api_key:
        print("Error: DATABENTO_API_KEY environment variable is not set.")
        print("Please check that it is defined in your ~/.bash_secrets file.")
        sys.exit(1)
        
    client = db.Historical(key=api_key)
    
    os.makedirs(args.output_dir, exist_ok=True)
    
    # Auto-detect symbology type for continuous futures contracts (e.g. ES.c.0, ZN.n.0)
    stype_in = args.stype_in
    if stype_in == "raw_symbol" and (".c." in args.symbol or ".n." in args.symbol):
        stype_in = "continuous"
        
    start_date = datetime.datetime.strptime(args.start_date, "%Y-%m-%d")

    def fetch_day(date_str):
        # Ask Databento whether the day has any records instead of guessing from the
        # weekday: CME Globex trades on Sunday evening, and holidays differ by venue.
        day = datetime.datetime.strptime(date_str, "%Y-%m-%d")
        try:
            count = client.metadata.get_record_count(
                dataset=args.dataset, schema=args.schema, symbols=args.symbol, stype_in=stype_in,
                start=date_str, end=(day + datetime.timedelta(days=1)).strftime("%Y-%m-%d"))
        except Exception as e:
            print(f"{date_str}: could not get the record count ({e}); not downloaded.")
            return
        if count == 0:
            print(f"{date_str}: no {args.schema} records for {args.symbol} in {args.dataset}; nothing to download.")
            return
        print(f"{date_str}: {count} {args.schema} records.")
        if args.schema == "mbo":
            output_path = os.path.join(args.output_dir, f"{args.symbol}_{date_str}.mbo.dbn.zst")
            download_mbo_raw(client, args.dataset, args.symbol, date_str, output_path, stype_in, args.yes)
        else:
            output_path = os.path.join(args.output_dir, f"{args.symbol}_{date_str}.tvms")
            convert_to_tvms(client, args.dataset, args.symbol, date_str, output_path, stype_in)

    if args.end_date:
        end_date = datetime.datetime.strptime(args.end_date, "%Y-%m-%d")
        current_date = start_date
        while current_date <= end_date:
            fetch_day(current_date.strftime("%Y-%m-%d"))
            current_date += datetime.timedelta(days=1)
    else:
        fetch_day(args.start_date)

if __name__ == "__main__":
    main()
