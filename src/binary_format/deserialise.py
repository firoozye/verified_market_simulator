import struct
from mmap import ACCESS_READ, mmap
from typing import Any, Generator

from src.binary_format.generated import Frame
from src.binary_format.generated.Order import Order


def read(filepath) -> Generator[Frame.Frame, Any, None]:
    with open(filepath, "rb") as f:
        with mmap(f.fileno(), 0, access=ACCESS_READ) as mm:
            pointer = 0
            max_pointer = mm.size()
            while pointer < max_pointer:
                size_prefix = mm[pointer : pointer + 4]
                (frame_size,) = struct.unpack("<I", size_prefix)
                pointer += 4

                chunk = mm[pointer : pointer + frame_size]
                frame = Frame.Frame.GetRootAs(chunk, 0)

                yield frame

                pointer += frame_size


reusable_order = Order()

i = 0

for frame in read("data/out.dat"):
    # Read the inline struct (Notice the capitalizations and parenthesis)
    msg = frame.Message()
    assert msg
    # print(
    #     f"Message ID: {msg.OrderId()} | Event: {msg.EventType()} | Time: {msg.Time()}"
    # )

    msg_order = msg.Order(reusable_order)
    assert msg_order
    # print(f"  -> Order Size: {msg_order.Size()} @ {msg_order.Price()}")

    snapshot = frame.Snapshot()
    assert snapshot
    # print(f"Snapshot Bids: {snapshot.BidsLength()} levels")

    if snapshot.BidsLength() > 0:
        best_bid = snapshot.Bids(0)
        assert best_bid
        # print(f"  -> Best Bid: {best_bid.Size()} @ {best_bid.Price()}")

    # if (i := i + 1) > 5:
    #     break
