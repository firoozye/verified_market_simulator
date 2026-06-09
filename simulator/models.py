from dataclasses import dataclass
from datetime import datetime
from enum import Enum

from algoMarketOrders import AlgoMarketOrders


class EventType(Enum):
    SUBMIT_ORDER = 1
    CANCEL = 2
    DELETE = 3
    EXECUTE_VISIBLE = 4
    EXECUTE_HIDDEN = 5
    CROSS_TRADE = 6
    TRADING_HALT = 7


class MessageDirection(Enum):
    SELL = -1
    BUY = 1


@dataclass(slots=True, frozen=True)
class Order:
    size: int
    price: int


@dataclass(slots=True, frozen=True)
class OrderWithId(Order):
    order_id: int


class OrderState(Enum):
    OPEN = 1
    PARTIALLY_FILLED = 2
    FILLED = 3
    CANCELED = 4


@dataclass(slots=True, frozen=True)
class AlgoOrder(Order):
    filled_size: int
    side: MessageDirection
    state: OrderState


@dataclass(slots=True, frozen=True)
class PartialMessage:
    event_type: EventType
    order: Order
    direction: MessageDirection
    order_id: int

    def to_message(self, time: datetime) -> "Message":
        return Message(
            event_type=self.event_type,
            order=self.order,
            direction=self.direction,
            order_id=self.order_id,
            time=time,
        )


@dataclass(slots=True, frozen=True)
class Message(PartialMessage):
    time: datetime


@dataclass(slots=True, frozen=True)
class Snapshot:
    asks: tuple[Order, ...]
    bids: tuple[Order, ...]

    def get_certain_depth(self, depth: int) -> "Snapshot":
        return Snapshot(asks=self.asks[:depth], bids=self.bids[:depth])


@dataclass(slots=True, frozen=False)
class MarketState:
    algoOrders: AlgoMarketOrders
    algoWaitingMessages: list[Message]
    latestMarketSnapshot: Snapshot


@dataclass(slots=True, frozen=True)
class VisibleMarketState:
    algoOrders: Snapshot
    combinedSnapshot: Snapshot
    pnl: int


@dataclass(slots=True, frozen=False)
class AlgorithmEvent:
    buy: MessageDirection
    size: int
    price: float


@dataclass(slots=True, frozen=True)
class TimedAlgorithmEvent:
    time: datetime
    event: AlgorithmEvent
