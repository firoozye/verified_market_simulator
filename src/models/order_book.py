import bisect
from abc import ABC
from dataclasses import dataclass, replace
from datetime import datetime
from typing import Generic, Self, TypeVar

from src.decorators import invariant

from .models import (
    EventType,
    MessageDirection,
    OrderWithId,
    PartialMessage,
    Snapshot,
)

Stats = TypeVar("Stats")


# A data structure representing the order book formed by the algorithm's orders, and the
# PnL from those orders.
@dataclass(slots=True, frozen=True)
class OrderBook(ABC, Generic[Stats]):
    stats: Stats
    bids: tuple[OrderWithId, ...] = ()
    asks: tuple[OrderWithId, ...] = ()

    @invariant("Maintains a sorted list of bids and asks")
    def add_new_message(self, message: PartialMessage, time: datetime) -> Self:
        if message.event_type == EventType.SUBMIT_ORDER:
            return self.submit_order_type(message, time)
        if message.event_type == EventType.CANCEL:
            return self.cancel_type(message.order_id, message.direction)
        raise ValueError("Unknown event_type for a message")

    def submit_order_type(self, message: PartialMessage, time: datetime) -> Self:
        order_with_id = OrderWithId(
            size=message.order.size,
            price=message.order.price,
            order_id=message.order_id,
        )
        if message.direction == MessageDirection.SELL:
            new_list = list(self.asks)
            bisect.insort(new_list, order_with_id, key=lambda x: (x.price, x.size))
            return replace(self, asks=tuple(new_list))
        else:
            new_list = list(self.bids)
            bisect.insort(new_list, order_with_id, key=lambda x: (-x.price, x.size))
            return replace(self, bids=tuple(new_list))

    def cancel_type(self, order_id: int, direction: MessageDirection) -> Self:
        if direction == MessageDirection.SELL:
            new_list = [order for order in self.asks if order.order_id != order_id]
            return replace(
                self,
                asks=tuple(new_list),
            )
        else:
            new_list = [order for order in self.bids if order.order_id != order_id]
            return replace(
                self,
                bids=tuple(new_list),
            )

    def get_immutable_snapshot(self) -> Snapshot:
        # this includes OrderWithId
        return Snapshot(asks=tuple(self.asks), bids=tuple(self.bids))

    @staticmethod
    def __get_order_from_tuple(
        orders: tuple[OrderWithId, ...], order_id: int
    ) -> OrderWithId | None:
        return next(
            (order for order in orders if order.order_id == order_id),
            None,
        )

    def get_order_with_id(
        self, order_id: int
    ) -> tuple[OrderWithId, MessageDirection] | None:
        if order := OrderBook.__get_order_from_tuple(self.asks, order_id):
            return order, MessageDirection.SELL

        if order := OrderBook.__get_order_from_tuple(self.bids, order_id):
            return order, MessageDirection.BUY

        return None
