import struct
from typing import Any, Generator

from src.binary_format.generated import Frame
from src.binary_format.generated.Order import Order


def read(filepath) -> Generator[Frame.Frame, Any, None]:
    with open(filepath, "rb") as f:
        while True:
            size_prefix = f.read(4)
            if size_prefix == b"":
                break

            (frame_size,) = struct.unpack("<I", size_prefix)
            print(frame_size)
            chunk = f.read(frame_size)

            frame = Frame.Frame.GetRootAs(chunk, 0)

            yield frame


reusable_order = Order()

for frame in read("data/out.dat"):
    # Read the inline struct (Notice the capitalizations and parenthesis)
    msg = frame.Message()
    assert msg
    print(
        f"Message ID: {msg.OrderId()} | Event: {msg.EventType()} | Time: {msg.Time()}"
    )

    # Read the nested struct fields
    msg_order = msg.Order(reusable_order)
    assert msg_order
    print(f"  -> Order Size: {msg_order.Size()} @ {msg_order.Price()}")

    # Read the table
    snapshot = frame.Snapshot()
    assert snapshot
    print(f"Snapshot Bids: {snapshot.BidsLength()} levels")

    # Iterate the vector using a C-style index loop
    if snapshot.BidsLength() > 0:
        best_bid = snapshot.Bids(0)
        assert best_bid
        print(f"  -> Best Bid: {best_bid.Size()} @ {best_bid.Price()}")

    print("-" * 40)
