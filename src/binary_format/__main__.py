from pathlib import Path

from src.binary_format.serialisable_models import EventType as FEventType
from src.binary_format.serialisable_models import Message as FMessage
from src.binary_format.serialisable_models import MessageDirection
from src.binary_format.serialisable_models import Order as FOrder
from src.binary_format.serialisable_models import Snapshot as FSnapshot
from src.binary_format.serialise import serialise
from src.models import Order, Snapshot
from src.models.models import Message
from src.streamer import Streamer


def order_serialiser(order: Order, default_id: int = 0) -> FOrder:
    return FOrder(id=default_id, size=order.size, price=order.price)


def message_serialiser(message: Message) -> FMessage | None:
    # Ignore EXECUTE_VISIBLE (4) and EXECUTE_HIDDEN (5)
    if message.event_type.value not in (4, 5):
        dt = message.time
        # Extract nanoseconds since midnight
        time_ns = int(
            (dt.hour * 3600 + dt.minute * 60 + dt.second) * 1_000_000_000
            + dt.microsecond * 1000
        )
        return FMessage(
            event_type=FEventType(message.event_type.value),
            order=order_serialiser(message.order, default_id=max(0, message.order_id)),
            direction=MessageDirection(message.direction.value),
            time=time_ns,
        )
    return None


def snapshot_serialiser(snapshot: Snapshot) -> FSnapshot:
    return FSnapshot(
        asks=tuple(order_serialiser(o) for o in snapshot.asks),
        bids=tuple(order_serialiser(o) for o in snapshot.bids),
    )


out_path = Path("data/output.bin")

if not out_path.exists():
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as s:
        print("Reading first message...")
        res = s.get_next()
        if res is None:
            print("No data found.")
            exit(0)

        initial_snapshot, first_message = res
        f_snapshot = snapshot_serialiser(initial_snapshot)

        def message_generator():
            i = 0
            f_msg = message_serialiser(first_message)
            if f_msg is not None:
                yield f_msg

            while True:
                res = s.get_next()
                if res is None:
                    break
                _, msg = res
                f_msg = message_serialiser(msg)
                if f_msg is not None:
                    yield f_msg
                print(i := i + 1)

        # Dynamically derive midnight from the first message's timestamp
        date_midnight = first_message.time.replace(
            hour=0, minute=0, second=0, microsecond=0
        )

        print("Serialising data...")
        serialise(
            out_path=out_path,
            initial_book=f_snapshot,
            messages=message_generator(),
            date_midnight=date_midnight,
        )
        print(f"Data serialised to {out_path}")
else:
    print(f"{out_path} already exists, skipping serialisation.")
    print(f"\n--- Testing Deserialiser on {out_path} ---")
    import struct
    from datetime import datetime, timedelta
    from mmap import ACCESS_READ, mmap

    from src.binary_format.generated.Frame import Frame
    from src.binary_format.generated.Metadata import Metadata
    from src.binary_format.generated.Order import Order as FOrderGen

    with open(out_path, "rb") as f:
        with mmap(f.fileno(), 0, access=ACCESS_READ) as mm:
            pointer = 0

            # Read magic bytes
            magic = mm[pointer : pointer + 4]
            pointer += 4

            if magic != b"TVMS":
                print(f"Error: Invalid magic bytes: {magic}")
            else:
                print("Magic bytes OK: TVMS")

                # Read Metadata
                size_prefix = mm[pointer : pointer + 4]
                (meta_size,) = struct.unpack("<I", size_prefix)

                metadata = Metadata.GetRootAs(mm, pointer + 4)
                pointer += 4 + meta_size

                midnight_epoch = metadata.MidnightEpoch()
                deserialised_date = datetime.fromtimestamp(midnight_epoch)
                print(
                    f"Metadata Midnight Epoch: {midnight_epoch} -> {deserialised_date}"
                )

                print("\nMessages:")
                max_pointer = mm.size()
                reusable_order = FOrderGen()

                count = 0
                while pointer < max_pointer:
                    size_prefix = mm[pointer : pointer + 4]
                    (frame_size,) = struct.unpack("<I", size_prefix)

                    frame = Frame.GetRootAs(mm, pointer + 4)
                    pointer += 4 + frame_size

                    msg = frame.Message()
                    if msg:
                        msg_order = msg.Order(reusable_order)

                        ns_since_midnight = msg.Time()
                        dt = deserialised_date + timedelta(
                            microseconds=ns_since_midnight / 1000
                        )

                        ev_type = msg.EventType()
                        direction = msg.Direction()
                        o_id = msg.OrderId()
                        size = msg_order.Size() if msg_order else 0
                        price = msg_order.Price() if msg_order else 0

                        print(
                            f"Message {count + 1}: Time={dt}, EventType={ev_type}, "
                            f"Direction={direction}, OrderId={o_id}, "
                            f"Size={size}, Price={price}"
                        )
                        count += 1

                        if count >= 20:
                            print("... stopping after 20 messages (test limit) ...")
                            break
