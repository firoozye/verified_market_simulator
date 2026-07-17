import struct
from collections.abc import Iterator
from datetime import datetime
from pathlib import Path

from src.binary_format.serialisable_models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    Snapshot,
)


def deserialise_dense(
    file_path: Path,
) -> tuple[datetime, Snapshot, Iterator[Message]]:
    f = open(file_path, "rb")

    # Magic bytes + Version (5 bytes)
    magic_version = f.read(5)
    if magic_version != b"TVMS\x01":
        f.close()
        raise ValueError("Invalid magic bytes or version")

    # Midnight epoch (8 bytes)
    epoch_bytes = f.read(8)
    midnight_epoch = struct.unpack("<Q", epoch_bytes)[0]
    date_midnight = datetime.fromtimestamp(midnight_epoch)

    # Snapshot Asks
    num_asks_bytes = f.read(4)
    num_asks = struct.unpack("<I", num_asks_bytes)[0]
    asks = []
    for _ in range(num_asks):
        ask_data = f.read(24)
        ask_id, ask_size, ask_price = struct.unpack("<QQq", ask_data)
        asks.append(Order(id=ask_id, size=ask_size, price=ask_price))

    # Snapshot Bids
    num_bids_bytes = f.read(4)
    num_bids = struct.unpack("<I", num_bids_bytes)[0]
    bids = []
    for _ in range(num_bids):
        bid_data = f.read(24)
        bid_id, bid_size, bid_price = struct.unpack("<QQq", bid_data)
        bids.append(Order(id=bid_id, size=bid_size, price=bid_price))

    snapshot = Snapshot(asks=tuple(asks), bids=tuple(bids))

    def message_generator() -> Iterator[Message]:
        try:
            while True:
                msg_data = f.read(34)
                if not msg_data or len(msg_data) < 34:
                    break

                (
                    event_type_val,
                    direction_val,
                    time_ns,
                    order_id,
                    size,
                    price,
                ) = struct.unpack("<BbQQQq", msg_data)

                yield Message(
                    event_type=EventType(event_type_val),
                    direction=MessageDirection(direction_val),
                    time=time_ns,
                    order=Order(id=order_id, size=size, price=price),
                )
        finally:
            f.close()

    return date_midnight, snapshot, message_generator()
