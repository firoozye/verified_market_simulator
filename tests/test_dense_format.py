from datetime import datetime
from pathlib import Path

from src.binary_format.deserialise import deserialise_dense
from src.binary_format.serialisable_models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    Snapshot,
)
from src.binary_format.serialise import serialise_dense


def test_dense_serialisation_round_trip(tmp_path: Path):
    out_path = tmp_path / "test.bin"

    date_midnight = datetime(2026, 1, 2)

    initial_book = Snapshot(
        asks=(
            Order(id=1, size=100, price=15000),
            Order(id=2, size=200, price=15010),
        ),
        bids=(
            Order(id=3, size=150, price=14990),
            Order(id=4, size=300, price=14980),
        ),
    )

    messages = [
        Message(
            event_type=EventType.SUBMIT_ORDER,
            direction=MessageDirection.BUY,
            time=123456789,
            order=Order(id=5, size=50, price=14990),
        ),
        Message(
            event_type=EventType.CANCEL,
            direction=MessageDirection.SELL,
            time=987654321,
            order=Order(id=1, size=100, price=15000),
        ),
    ]

    # Write it
    serialise_dense(out_path, initial_book, iter(messages), date_midnight)

    # Read it back
    parsed_date, parsed_book, parsed_msg_gen = deserialise_dense(out_path)
    parsed_messages = list(parsed_msg_gen)

    # Asserts
    assert parsed_date == date_midnight
    assert parsed_book.asks == initial_book.asks
    assert parsed_book.bids == initial_book.bids
    assert parsed_messages == messages
