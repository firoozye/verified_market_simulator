import datetime
from pathlib import Path

from flatbuffers import Builder

from src.binary_format.generated import Frame, Message, Order, Snapshot
from src.streamer import Streamer

with open("data/out.dat", "wb") as f:
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as s:
        i = 0
        res = s.get_next()
        while res is not None:
            i += 1
            print(i)
            snapshot, message = res

            builder = Builder(1024)

            Snapshot.StartAsksVector(builder, len(snapshot.asks))

            for ask in reversed(snapshot.asks):
                Order.CreateOrder(builder, ask.size, ask.price)

            asks_offset = builder.EndVector()

            Snapshot.StartBidsVector(builder, len(snapshot.bids))

            for bid in reversed(snapshot.bids):
                Order.CreateOrder(builder, bid.size, bid.price)

            bids_offset = builder.EndVector()

            Snapshot.Start(builder)
            Snapshot.AddAsks(builder, asks_offset)
            Snapshot.AddBids(builder, bids_offset)
            snapshot_offset = Snapshot.End(builder)

            Frame.Start(builder)
            Frame.AddSnapshot(builder, snapshot_offset)
            Frame.AddMessage(
                builder,
                Message.CreateMessage(
                    builder,
                    message.event_type.value,
                    message.order.size,
                    message.order.price,
                    message.direction.value,
                    message.order_id,
                    int(
                        (message.time - datetime.datetime(1970, 1, 1)).total_seconds()
                        * 10**9
                    ),
                ),
            )
            frame_offset = Frame.End(builder)
            builder.FinishSizePrefixed(frame_offset)
            raw_bytes = builder.Output()
            f.write(raw_bytes)

            res = s.get_next()
