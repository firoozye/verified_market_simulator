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

    print("Pass 1: Discovering Pre-Existing Orders...")
    known_ids = set()
    # order_id -> {"price": int, "direction": int, "size": int}
    pre_existing_orders = {}

    with open(message_file, "r") as f:
        reader = csv.reader(f)
        for row in reader:
            time_ns = parse_time(row[0])
            event_type = int(row[1])
            order_id = int(row[2])
            size = int(row[3])
            price = int(row[4])
            direction = int(row[5])

            if event_type == 1:
                known_ids.add(order_id)
            elif event_type in (2, 3, 4):
                if order_id not in known_ids:
                    if order_id not in pre_existing_orders:
                        pre_existing_orders[order_id] = {
                            "price": price,
                            "direction": direction,
                            "size": 0,
                            "first_exec_time": float("inf"),
                        }
                    pre_existing_orders[order_id]["size"] += size
                    if event_type == 4:
                        pre_existing_orders[order_id]["first_exec_time"] = min(
                            pre_existing_orders[order_id]["first_exec_time"], time_ns
                        )

    print(f"Found {len(pre_existing_orders)} pre-existing orders.")

    print("Reconstructing Initial Snapshot...")
    snapshot_asks = {}
    snapshot_bids = {}

    if str(orderbook_file).lower() != "none":
        # Extract initial snapshot
        with open(orderbook_file, "r") as f:
            reader = csv.reader(f)
            try:
                row = next(reader)
            except StopIteration:
                print("Orderbook file is empty!")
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

    # Filter out orders that never executed to prevent time-travel ghost orders
    # If they never executed, they either safely belong to the anonymous
    # block (if from 09:30) or they were submitted out-of-depth mid-day and
    # shouldn't be in the initial book at all.
    active_pre_existing = {
        oid: info
        for oid, info in pre_existing_orders.items()
        if info["first_exec_time"] != float("inf")
    }

    # We also update the global dict so Pass 2 correctly maps un-executed
    # mid-day cancels to synthetic IDs
    pre_existing_orders = active_pre_existing

    # Subtract pre-existing Event 4 orders from the snapshot to prevent double-counting,
    # but DO NOT inject them into the initial book here. We will inject them
    # just-in-time.
    for order_id, info in pre_existing_orders.items():
        if info["first_exec_time"] != float("inf"):
            price = info["price"]
            direction = info["direction"]
            size = info["size"]
            if direction == -1:  # SELL / ASK
                if price in snapshot_asks:
                    snapshot_asks[price] -= size
            else:  # BUY / BID
                if price in snapshot_bids:
                    snapshot_bids[price] -= size

    # Add remaining anonymous blocks
    SYNTHETIC_ID_BASE = 1_000_000_000_000
    for price, size in snapshot_asks.items():
        if size > 0:
            asks.append(Order(id=SYNTHETIC_ID_BASE + price, size=size, price=price))
    for price, size in snapshot_bids.items():
        if size > 0:
            bids.append(Order(id=SYNTHETIC_ID_BASE + price, size=size, price=price))

    # Sort strictly by price (bids descending, asks ascending) for binary format
    asks.sort(key=lambda o: o.price)
    bids.sort(key=lambda o: o.price, reverse=True)

    initial_book = Snapshot(asks=tuple(asks), bids=tuple(bids))

    print("Pass 2: Generating Binary Feed...")

    def message_generator():
        synthetic_id = 1_000_000_000_000
        with open(message_file, "r") as f:
            reader = csv.reader(f)
            for row in reader:
                time_ns = parse_time(row[0])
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

                # For unknown order_ids hitting anonymous blocks
                # We use the synthetic ID
                if order_id not in known_ids and order_id not in pre_existing_orders:
                    # It must be hitting an anonymous block
                    order_id = SYNTHETIC_ID_BASE + price

                if event_type_raw == 1:
                    yield Message(
                        event_type=EventType.SUBMIT_ORDER,
                        order=Order(id=order_id, size=size, price=price),
                        direction=direction,
                        time=time_ns,
                    )
                elif event_type_raw == 2:
                    yield Message(
                        event_type=EventType.CANCEL,
                        order=Order(id=order_id, size=size, price=price),
                        direction=direction,
                        time=time_ns,
                    )
                elif event_type_raw == 3:
                    yield Message(
                        event_type=EventType.DELETE,
                        order=Order(id=order_id, size=size, price=price),
                        direction=direction,
                        time=time_ns,
                    )
                elif event_type_raw == 4:
                    if order_id in pre_existing_orders:
                        # Dynamically inject the out-of-depth resting order just
                        # before it gets executed
                        yield Message(
                            event_type=EventType.SUBMIT_ORDER,
                            order=Order(id=order_id, size=size, price=price),
                            direction=direction,
                            time=time_ns,
                        )

                    # EXECUTE_VISIBLE -> Aggressive SUBMIT_ORDER
                    # We flip the direction! If resting was SELL(-1),
                    # aggressive is BUY(1)
                    aggressive_direction = (
                        MessageDirection.BUY
                        if direction == MessageDirection.SELL
                        else MessageDirection.SELL
                    )

                    synthetic_id += 1
                    yield Message(
                        event_type=EventType.SUBMIT_IOC,
                        order=Order(id=synthetic_id, size=size, price=price),
                        direction=aggressive_direction,
                        time=time_ns,
                    )
                elif event_type_raw == 5:
                    pass
                elif event_type_raw == 6:
                    yield Message(
                        event_type=EventType.CROSS_TRADE,
                        order=Order(id=order_id, size=size, price=price),
                        direction=direction,
                        time=time_ns,
                    )
                elif event_type_raw == 7:
                    yield Message(
                        event_type=EventType.TRADING_HALT,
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
