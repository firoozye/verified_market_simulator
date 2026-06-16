from datetime import datetime
from pathlib import Path
from typing import TextIO

from src.models.models import EventType, Message, MessageDirection, Order, Snapshot


def parse_message(line: str) -> Message:
    time, event_type, order_id, size, price, direction, *_ = line.strip().split(",")
    return Message(
        time=datetime.fromtimestamp(float(time)),
        event_type=EventType(int(event_type)),
        order_id=int(order_id),
        order=Order(int(size), int(price)),
        direction=MessageDirection(int(direction)),
    )


def parse_snapshot(line: str) -> Snapshot:
    asks: list[Order] = []
    bids: list[Order] = []

    tokens = line.strip().split(",")
    for i in range(0, len(tokens) - 3, 4):
        asks.append(Order(int(tokens[i + 1]), int(tokens[i])))
        bids.append(Order(int(tokens[i + 3]), int(tokens[i + 2])))

    return Snapshot(tuple(asks), tuple(bids))


class Streamer:
    def __init__(self, orderbook_path: Path, messages_path: Path):
        self.f_orderbooks: TextIO = open(orderbook_path, "rt")
        self.f_messages: TextIO = open(messages_path, "rt")

    def get_next(self) -> tuple[Snapshot, datetime] | None:
        msg_line = self.f_messages.readline()
        o_line = self.f_orderbooks.readline()

        if msg_line and o_line:
            return (parse_snapshot(o_line), parse_message(msg_line).time)
        return None

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):  # pyright: ignore[reportMissingParameterType, reportUnknownParameterType]
        self.close()

    def close(self):
        self.f_orderbooks.close()
        self.f_messages.close()
