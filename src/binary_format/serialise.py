import struct
from collections.abc import Iterator
from datetime import datetime
from pathlib import Path

from flatbuffers.builder import Builder

import src.binary_format.generated.Message as FMessage
import src.binary_format.generated.Order as FOrder
import src.binary_format.generated.Snapshot as FSnapshot
from src.binary_format.generated import Frame, Metadata
from src.binary_format.serialisable_models import Message, Snapshot


def serialise(
    out_path: Path,
    initial_book: Snapshot,
    messages: Iterator[Message],
    date_midnight: datetime,
):
    MAGIC_BYTES = b"TVMS"  # The Verified Market Simulator
    with open(out_path, "wb") as f:
        f.write(MAGIC_BYTES)

        # Metadata
        # =========================================================
        builder = Builder(1024)

        FSnapshot.StartAsksVector(builder, len(initial_book.asks))

        for ask in reversed(initial_book.asks):
            FOrder.CreateOrder(builder, ask.id, ask.size, ask.price)

        asks_offset = builder.EndVector()

        FSnapshot.StartBidsVector(builder, len(initial_book.bids))

        for bid in reversed(initial_book.bids):
            FOrder.CreateOrder(builder, bid.id, bid.size, bid.price)

        bids_offset = builder.EndVector()

        FSnapshot.Start(builder)
        FSnapshot.AddAsks(builder, asks_offset)
        FSnapshot.AddBids(builder, bids_offset)
        snapshot_offset = FSnapshot.End(builder)

        Metadata.Start(builder)
        Metadata.AddMidnightEpoch(builder, int(date_midnight.timestamp()))
        Metadata.AddInitialBook(builder, snapshot_offset)
        metadata_offset = Metadata.End(builder)
        builder.FinishSizePrefixed(metadata_offset)

        raw_bytes = builder.Output()
        f.write(raw_bytes)

        for message in messages:
            builder.Clear()

            Frame.Start(builder)
            Frame.AddMessage(
                builder,
                FMessage.CreateMessage(
                    builder,
                    message.order.id,
                    message.order.size,
                    message.order.price,
                    message.time,
                    message.event_type.value,
                    message.direction.value,
                ),
            )
            frame_offset = Frame.End(builder)
            builder.FinishSizePrefixed(frame_offset)
            raw_bytes = builder.Output()
            f.write(raw_bytes)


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
        # Message struct: event_type(B), direction(b), time(Q), id(Q), size(Q), price(q)
        for msg in messages:
            f.write(
                struct.pack(
                    "<BbQQQq",
                    msg.event_type.value,
                    msg.direction.value,
                    msg.time,
                    msg.order.id,
                    msg.order.size,
                    msg.order.price,
                )
            )
