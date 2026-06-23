import re
from datetime import datetime, timedelta
from pathlib import Path
from typing import TextIO
from zoneinfo import ZoneInfo

from src.models import EventType, Message, MessageDirection, Order, Snapshot


class PathMismatchError(ValueError):
    """Raised when message and orderbook file attributes do not align."""

    pass


def parse_message(line: str, date: datetime) -> Message:
    time, event_type, order_id, size, price, direction, *_ = line.strip().split(",")
    return Message(
        time=date + timedelta(seconds=float(time)),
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
    def __init__(
        self, orderbook_path: Path, messages_path: Path, date: datetime | None = None
    ):
        self.f_orderbooks: TextIO = open(orderbook_path, "rt")
        self.f_messages: TextIO = open(messages_path, "rt")

        parsed_date = self.check_paths(orderbook_path, messages_path)
        if date is not None:
            self.date = date
        elif parsed_date is not None:
            self.date = parsed_date
        else:
            raise ValueError(
                "Could not parse date from filenames. "
                "Files must follow the Lobster naming convention, "
                "or an explicit `date` must be provided."
            )

    def get_next(self) -> tuple[Snapshot, Message] | None:
        msg_line = self.f_messages.readline()
        o_line = self.f_orderbooks.readline()

        if msg_line and o_line:
            return (
                parse_snapshot(o_line),
                parse_message(msg_line, self.date),
            )
        return None

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):  # pyright: ignore[reportMissingParameterType, reportUnknownParameterType]
        self.close()

    def close(self):
        self.f_orderbooks.close()
        self.f_messages.close()

    @staticmethod
    def check_paths(orderbook_path: Path, messages_path: Path) -> datetime | None:
        messages_match = re.search(
            r"^([A-Z]+)_([-0-9]+)_([0-9]+)_([0-9]+)_([a-z]+)_([0-9]+)\.csv$",
            messages_path.name,
        )
        orderbook_match = re.search(
            r"^([A-Z]+)_([-0-9]+)_([0-9]+)_([0-9]+)_([a-z]+)_([0-9]+)\.csv$",
            orderbook_path.name,
        )

        if messages_match and orderbook_match:
            (
                messages_symbol,
                messages_date,
                messages_start_time,
                messages_end_time,
                messages_variant,
                messages_depth,
            ) = messages_match.groups()

            (
                orderbook_symbol,
                orderbook_date,
                orderbook_start_time,
                orderbook_end_time,
                orderbook_variant,
                orderbook_depth,
            ) = orderbook_match.groups()

            messages_meta = (
                messages_symbol,
                messages_date,
                messages_start_time,
                messages_end_time,
                messages_depth,
            )
            orderbook_meta = (
                orderbook_symbol,
                orderbook_date,
                orderbook_start_time,
                orderbook_end_time,
                orderbook_depth,
            )

            if (
                messages_meta != orderbook_meta
                or messages_variant != "message"
                or orderbook_variant != "orderbook"
            ):
                raise PathMismatchError(
                    "Mismatched paths.\n",
                    (
                        f"Messages metadata: {messages_meta} "
                        f"(variant: {messages_variant})\n"
                    ),
                    (
                        f"Orderbook metadata: {orderbook_meta} "
                        f"(variant: {orderbook_variant})"
                    ),
                )

            date_match = re.search(r"([0-9]+)-([0-9]+)-([0-9]+)", messages_date)
            if date_match:
                year, month, day = date_match.groups()
                return datetime(
                    year=int(year),
                    month=int(month),
                    day=int(day),
                    tzinfo=ZoneInfo("America/New_York"),
                )

        return None
