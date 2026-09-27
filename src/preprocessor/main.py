import csv
import sys
from datetime import datetime
from pathlib import Path

from src.binary_format.serialisable_models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    Snapshot,
)
from src.binary_format.serialise import serialise_dense


def parse_time(time_str: str) -> int:
    # Convert to nanoseconds without floating-point precision loss.
    s = time_str.strip()
    seconds_str, dot, frac_str = s.partition(".")
    frac_ns = int((frac_str + "000000000")[:9]) if dot else 0
    return int(seconds_str) * 1_000_000_000 + frac_ns


def main():
    if len(sys.argv) != 4:
        print(
            "Usage: python -m src.preprocessor.main "
            "<message_csv> <orderbook_csv> <output_bin>"
        )
        sys.exit(1)

    message_file = Path(sys.argv[1])
    orderbook_file = Path(sys.argv[2])
    out_path = Path(sys.argv[3])

    print("Reconstructing Initial Snapshot...")
    snapshot_asks = {}
    snapshot_bids = {}

    start_time_ns = 0
    if str(orderbook_file).lower() != "none":
        with open(orderbook_file, "r") as f_ob, open(message_file, "r") as f_msg:
            reader_ob = csv.reader(f_ob)
            reader_msg = csv.reader(f_msg)
            row = None
            for r_ob, r_msg in zip(reader_ob, reader_msg):
                num_asks = sum(1 for i in range(0, len(r_ob), 4) if int(r_ob[i]) > 0 and int(r_ob[i]) != 9999999999)
                num_bids = sum(1 for i in range(2, len(r_ob), 4) if int(r_ob[i]) > 0 and int(r_ob[i]) != -9999999999)
                time_ns = parse_time(r_msg[0])
                if time_ns >= 34140_000_000_000 and num_asks >= 10 and num_bids >= 10:
                    row = r_ob
                    start_time_ns = time_ns
                    break
            if row is None:
                print("Orderbook file contains no populated snapshots!")
                sys.exit(1)

        # LOBSTER orderbook format: Ask Price 1, Ask Size 1, Bid Price 1,
        # Bid Size 1, ...
        for i in range(0, len(row), 4):
            ap = int(row[i])
            av = int(row[i + 1])
            bp = int(row[i + 2])
            bv = int(row[i + 3])

            if ap > 0 and ap != 9999999999:  # Ignore dummy placeholder levels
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

    print(f"Initial Asks: {len(initial_book.asks)}")
    print(f"Initial Bids: {len(initial_book.bids)}")
    print(f"Start Time NS: {start_time_ns}")

    print("Pass 2: Generating Binary Feed...")

    def message_generator():
        with open(message_file, "r") as f:
            reader = csv.reader(f)
            for row in reader:
                time_ns = parse_time(row[0])
                if time_ns < start_time_ns:
                    continue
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

    # Date parse from filename (e.g. AAPL_2026-01-02_...)
    date_str = message_file.name.split("_")[1]
    date_midnight = datetime.strptime(date_str, "%Y-%m-%d")

    serialise_dense(out_path, initial_book, message_generator(), date_midnight)
    print(f"Successfully generated {out_path} in dense format!")


if __name__ == "__main__":
    main()
