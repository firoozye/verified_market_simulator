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

def main():
    parser = argparse.ArgumentParser(description="Download and compile Databento MBP-10 data to TVMS format")
    parser.add_argument("symbol", help="Ticker symbol (e.g. AAPL, or ES.c.0 for CME S&P 500 front month futures)")
    parser.add_argument("start_date", help="Date in YYYY-MM-DD format (or start of range)")
    parser.add_argument("--end-date", help="Optional end date in YYYY-MM-DD format for date range")
    parser.add_argument("--dataset", default="XNAS.ITCH", help="Databento dataset ID (default: XNAS.ITCH for Nasdaq equities, use GLBX.MDP3 for CME Globex futures)")
    parser.add_argument("--stype-in", default="raw_symbol", choices=["raw_symbol", "continuous", "parent", "instrument_id"], 
                        help="Input symbol type (default: raw_symbol; auto-detects 'continuous' if symbol contains '.c.' or '.n.')")
    parser.add_argument("--output-dir", default="data", help="Output directory to save files (default: 'data')")
    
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
    
    if args.end_date:
        end_date = datetime.datetime.strptime(args.end_date, "%Y-%m-%d")
        current_date = start_date
        while current_date <= end_date:
            # Skip weekends (US markets are closed)
            if current_date.weekday() < 5:
                date_str = current_date.strftime("%Y-%m-%d")
                output_path = os.path.join(args.output_dir, f"{args.symbol}_{date_str}.tvms")
                convert_to_tvms(client, args.dataset, args.symbol, date_str, output_path, stype_in)
            current_date += datetime.timedelta(days=1)
    else:
        date_str = args.start_date
        output_path = os.path.join(args.output_dir, f"{args.symbol}_{date_str}.tvms")
        convert_to_tvms(client, args.dataset, args.symbol, date_str, output_path, stype_in)

if __name__ == "__main__":
    main()
