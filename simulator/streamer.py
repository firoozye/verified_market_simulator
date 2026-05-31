from datetime import datetime
from pathlib import Path
from typing import TextIO

from simulator.models import EventType, Message, MessageDirection, Order, Snapshot


def parse_message(line: str) -> Message:
    time, event_type, order_id, size, price, direction, _ = line.split(",")
    return Message(
        datetime.fromtimestamp(float(time)),
        EventType(int(event_type)),
        int(order_id),
        Order(int(size), int(price)),
        MessageDirection(int(direction)),
    )


def parse_snapshot(line: str) -> Snapshot:
    asks: list[Order] = []
    bids: list[Order] = []

    l = line.split(",")
    while len(l) != 0:
        ask_price, ask_size, bid_price, bid_size, *l = l
        asks.append(Order(int(ask_size), int(ask_price)))
        bids.append(Order(int(bid_size), int(bid_price)))
    return Snapshot(tuple(asks), tuple(bids))


class Streamer:
    curr: tuple[Message, Snapshot] 
    last_ask_time: datetime = datetime.fromtimestamp(0)

    def __init__(self, orderbook_path: Path, messages_path: Path):
        self.f_orderbooks: TextIO = open(orderbook_path, "rt")
        self.f_messages: TextIO = open(messages_path, "rt")
        self._advance_to_next_row()

    def _advance_to_next_row(self):
        m = self.f_messages.readline()
        o = self.f_orderbooks.readline()
        if len(m) == 0 or len(o) == 0:
            raise Exception("File has no more rows")
        else:
            self.curr = (parse_message(m), parse_snapshot(o))

    def next_available_snapshot(self, now: datetime) -> Snapshot | None:
        print(now)
        if now < self.last_ask_time:
            raise NotImplementedError
        elif now < self.curr[0].time:
            return None
        else:
            last = self.curr
            while now > self.curr[0].time:
                last = self.curr
                self._advance_to_next_row()
            self.last_ask_time = now
            return last[1]

    def __del__(self):
        self.f_orderbooks.close()
        self.f_messages.close()
