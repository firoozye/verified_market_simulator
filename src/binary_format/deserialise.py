import datetime
import struct
from datetime import timedelta
from mmap import ACCESS_READ, mmap
from typing import Any, Generator

from src.binary_format.generated import Frame
from src.binary_format.generated.Order import Order
from src.models import EventType, Message, MessageDirection, Snapshot
from src.models import Order as SOrder


def read(filepath) -> Generator[Frame.Frame, Any, None]:
    with open(filepath, "rb") as f:
        with mmap(f.fileno(), 0, access=ACCESS_READ) as mm:
            pointer = 0
            max_pointer = mm.size()
            while pointer < max_pointer:
                size_prefix = mm[pointer : pointer + 4]
                (frame_size,) = struct.unpack("<I", size_prefix)

                frame = Frame.Frame.GetRootAs(mm, pointer + 4)

                yield frame

                pointer += 4 + frame_size


reusable_order = Order()

j = 0

for frame in read("data/out.dat"):
    msg = frame.Message()
    assert msg
    msg_order = msg.Order(reusable_order)
    assert msg_order
    serialised_msg: Message = Message(
        event_type=EventType(msg.EventType()),
        order=SOrder(price=msg_order.Price(), size=msg_order.Size()),
        direction=MessageDirection(msg.Direction()),
        order_id=msg.OrderId(),
        time=datetime.datetime(1970, 1, 1) + timedelta(seconds=(msg.Time() / (10**9))),
    )

    snapshot = frame.Snapshot()
    assert snapshot

    assert snapshot.BidsLength() > 0
    bids = []
    for i in range(snapshot.BidsLength()):
        b = snapshot.Bids(i)
        assert b
        bids.append(SOrder(size=b.Size(), price=b.Price()))

    assert snapshot.AsksLength() > 0
    asks = []
    for i in range(snapshot.AsksLength()):
        a = snapshot.Asks(i)
        assert a
        asks.append(SOrder(size=a.Size(), price=a.Price()))

    serialised_snapshot = Snapshot(asks=tuple(asks), bids=tuple(bids))
    print(j := j + 1)
