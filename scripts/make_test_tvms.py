import os
import sys
from datetime import datetime
from pathlib import Path

# Ensure repo root is on sys.path
root_dir = Path(__file__).resolve().parent.parent
if str(root_dir) not in sys.path:
    sys.path.insert(0, str(root_dir))

from src.binary_format.serialisable_models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    Snapshot,
)
from src.binary_format.serialise import serialise_dense


def generate_fixture(out_path: Path):
    book = Snapshot(
        asks=(
            Order(id=101, size=150, price=15000),
            Order(id=102, size=300, price=15050),
        ),
        bids=(
            Order(id=201, size=200, price=14950),
            Order(id=202, size=400, price=14900),
        ),
    )
    msgs = [
        Message(
            event_type=EventType.SUBMIT_ORDER,
            direction=MessageDirection.BUY,
            time=34200000000000,
            order=Order(id=301, size=50, price=14960),
        ),
        Message(
            event_type=EventType.CANCEL,
            direction=MessageDirection.SELL,
            time=34200000050000,
            order=Order(id=101, size=50, price=15000),
        ),
        Message(
            event_type=EventType.DELETE,
            direction=MessageDirection.BUY,
            time=34200000100000,
            order=Order(id=202, size=400, price=14900),
        ),
        Message(
            event_type=EventType.EXECUTE_VISIBLE,
            direction=MessageDirection.SELL,
            time=34200000150000,
            order=Order(id=102, size=100, price=15050),
        ),
    ]
    midnight = datetime.fromtimestamp(1767312000)
    serialise_dense(out_path, book, iter(msgs), midnight)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: make_test_tvms.py <out_path>")
        sys.exit(1)
    generate_fixture(Path(sys.argv[1]))
