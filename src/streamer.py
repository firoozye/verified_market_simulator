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
    next_event: tuple[Message, str]
    latest_snapshot: Snapshot | None
    last_ask_time: datetime

    def __init__(self, orderbook_path: Path, messages_path: Path):
        self.f_orderbooks: TextIO = open(orderbook_path, "rt")
        self.f_messages: TextIO = open(messages_path, "rt")
        self.latest_snapshot = None
        self.last_ask_time = datetime.fromtimestamp(0)

        msg_line = self.f_messages.readline()
        ob_line = self.f_orderbooks.readline()

        if msg_line and ob_line:
            self.next_event = (parse_message(msg_line), ob_line)
        else:
            raise Exception("End of file")

    def _advance_to_now(self, now: datetime):
        valid_ob_line = ""
        advanced = False

        while self.next_event[0].time < now:
            advanced = True
            valid_ob_line = self.next_event[1]

            msg_line = self.f_messages.readline()
            ob_line = self.f_orderbooks.readline()

            if msg_line and ob_line:
                self.next_event = (parse_message(msg_line), ob_line)
            else:
                raise Exception("End of file")
        if advanced:
            self.latest_snapshot = parse_snapshot(valid_ob_line)

    def next_available_snapshot(self, now: datetime) -> Snapshot | None:
        if now < self.last_ask_time:
            raise NotImplementedError

        self.last_ask_time = now
        if now < self.next_event[0].time:
            return None
        else:
            self._advance_to_now(now)
            return self.latest_snapshot

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):  # pyright: ignore[reportMissingParameterType, reportUnknownParameterType]
        self.close()

    def close(self):
        self.f_orderbooks.close()
        self.f_messages.close()
