import struct
from collections.abc import Iterator
from datetime import datetime
from pathlib import Path

from src.binary_format.serialisable_models import Message, Snapshot


def serialise_dense(
    out_path: Path,
    initial_book: Snapshot,
    messages: Iterator[Message],
    date_midnight: datetime,
):
    with open(out_path, "wb") as f:
        # Magic bytes + Version (1)
        f.write(b"TVMS\x01")

        # Midnight epoch (uint64)
        f.write(struct.pack("<Q", int(date_midnight.timestamp())))

        # Snapshot Asks
        f.write(struct.pack("<I", len(initial_book.asks)))
        for ask in initial_book.asks:
            f.write(struct.pack("<QQq", ask.id, ask.size, ask.price))

        # Snapshot Bids
        f.write(struct.pack("<I", len(initial_book.bids)))
        for bid in initial_book.bids:
            f.write(struct.pack("<QQq", bid.id, bid.size, bid.price))

        # Messages
        # Message struct: event_type(B), direction(b), time(Q), id(q), size(Q), price(q)
        for msg in messages:
            try:
                f.write(
                    struct.pack(
                        "<BbQqQq",
                        msg.event_type.value,
                        msg.direction.value,
                        msg.time,
                        msg.order.id,
                        msg.order.size,
                        msg.order.price,
                    )
                )
            except struct.error as e:
                print(f"Error packing message: {msg}")
                raise e
