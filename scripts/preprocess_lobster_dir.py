import os
import sys

# Add the project root directory to the python path to allow importing from src
sys.path.append(os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import glob
import argparse
from pathlib import Path
from src.binary_format.serialisable_models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    Snapshot,
)
from src.binary_format.serialise import serialise_dense
from src.preprocessor.main import parse_time

def preprocess_single_day(message_file, orderbook_file, output_path):
    print(f"Processing {message_file.name}...")
    
    # 1. Reconstruct initial snapshot
    snapshot_asks = {}
    snapshot_bids = {}
    
    if str(orderbook_file).lower() != "none" and os.path.exists(orderbook_file):
        with open(orderbook_file, "r") as f:
            # Simple fast line reader to get first line
            first_line = f.readline().strip()
            if not first_line:
                print(f"Warning: Orderbook file {orderbook_file.name} is empty.")
                return False
            row = first_line.split(",")
            
        for i in range(0, len(row), 4):
            if i + 3 >= len(row):
                break
            ap = int(row[i])
            av = int(row[i + 1])
            bp = int(row[i + 2])
            bv = int(row[i + 3])
            
            if ap > 0 and ap != 9999999999:
                snapshot_asks[ap] = snapshot_asks.get(ap, 0) + av
            if bp > 0 and bp != -9999999999:
                snapshot_bids[bp] = snapshot_bids.get(bp, 0) + bv
                
    asks = []
    bids = []
    SYNTHETIC_ID_BASE = 1_000_000_000_000
    for price, size in snapshot_asks.items():
        if size > 0:
            asks.append(Order(id=SYNTHETIC_ID_BASE + price, size=size, price=price))
    for price, size in snapshot_bids.items():
        if size > 0:
            bids.append(Order(id=SYNTHETIC_ID_BASE + price, size=size, price=price))
            
    asks.sort(key=lambda o: o.price)
    bids.sort(key=lambda o: o.price, reverse=True)
    initial_book = Snapshot(asks=tuple(asks), bids=tuple(bids))
    
    # 2. Generator for updates
    def message_generator():
        with open(message_file, "r") as f:
            for line_idx, line in enumerate(f):
                row = line.strip().split(",")
                if len(row) < 6:
                    continue
                time_ns = parse_time(row[0])
                # Skip late updates if they cross the market close threshold (similar to main preprocessor)
                if time_ns >= 57600_000_000_000:
                    break
                    
                event_type_raw = int(row[1])
                order_id = int(row[2])
                size = int(row[3])
                price = int(row[4])
                direction_raw = int(row[5])
                
                direction = (
                    MessageDirection(direction_raw)
                    if direction_raw in (-1, 1)
                    else MessageDirection.UNKNOWN
                )
                
                try:
                    ev_type = EventType(event_type_raw)
                except ValueError:
                    ev_type = EventType.UNKNOWN
                    
                yield Message(
                    event_type=ev_type,
                    order=Order(id=order_id, size=size, price=price),
                    direction=direction,
                    time=time_ns,
                )
                
    # Parse date from filename (e.g. AAPL_2026-03-02_...)
    # LOBSTER filenames typically start with ticker_date_
    name_parts = message_file.name.split("_")
    date_str = None
    for part in name_parts:
        # Simple date regex match (YYYY-MM-DD)
        if len(part) == 10 and part[4] == "-" and part[7] == "-":
            date_str = part
            break
            
    if not date_str:
        print(f"Error: Could not extract date from message filename '{message_file.name}'")
        return False
        
    from datetime import datetime
    date_midnight = datetime.strptime(date_str, "%Y-%m-%d")
    
    serialise_dense(output_path, initial_book, message_generator(), date_midnight)
    print(f"Compiled -> {output_path}")
    return True

def main():
    parser = argparse.ArgumentParser(description="Batch preprocess extracted LOBSTER directories to TVMS format")
    parser.add_argument("input_dir", help="Path to the directory containing extracted LOBSTER CSV files")
    parser.add_argument("--output-dir", default="data", help="Output directory to save TVMS files (default: 'data')")
    
    args = parser.parse_args()
    
    input_path = Path(args.input_dir)
    if not input_path.exists():
        print(f"Error: Input directory '{args.input_dir}' does not exist.")
        sys.exit(1)
        
    os.makedirs(args.output_dir, exist_ok=True)
    
    # LOBSTER files are named like: SYMBOL_YYYY-MM-DD_start_end_message_levels.csv
    # We find all files matching *message*.csv
    message_pattern = os.path.join(input_path, "**", "*_message_*.csv")
    message_files = glob.glob(message_pattern, recursive=True)
    
    if not message_files:
        # Fall back to checking root of the directory
        message_pattern = os.path.join(input_path, "*_message_*.csv")
        message_files = glob.glob(message_pattern)
        
    if not message_files:
        print(f"No message CSV files found in {input_path} matching pattern '*_message_*.csv'")
        sys.exit(1)
        
    print(f"Found {len(message_files)} trading day datasets to process.")
    message_files.sort()
    
    success_count = 0
    for msg_path_str in message_files:
        msg_file = Path(msg_path_str)
        # Find matching orderbook file by replacing "message" with "orderbook" in the filename
        ob_file_str = msg_path_str.replace("message", "orderbook")
        ob_file = Path(ob_file_str)
        
        if not ob_file.exists():
            print(f"Warning: Corresponding orderbook file not found for {msg_file.name}. Skipping.")
            continue
            
        # Parse ticker symbol and date from filename
        parts = msg_file.name.split("_")
        symbol = parts[0].upper()
        date_str = None
        for part in parts:
            if len(part) == 10 and part[4] == "-" and part[7] == "-":
                date_str = part
                break
                
        if not date_str:
            continue
            
        output_filename = f"{symbol}_{date_str}.tvms"
        output_path = os.path.join(args.output_dir, output_filename)
        
        success = preprocess_single_day(msg_file, ob_file, output_path)
        if success:
            success_count += 1
            
    print(f"\nBatch processing finished. Successfully compiled {success_count} / {len(message_files)} datasets.")

if __name__ == "__main__":
    main()
