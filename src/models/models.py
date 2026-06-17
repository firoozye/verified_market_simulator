from dataclasses import dataclass
from datetime import datetime
from enum import Enum

type Price = int
type OrderId = int
type OrderQueueIt = tuple[OrderId, int]  # (order_id, queue_position)
type OrderQueue = tuple[OrderQueueIt, ...]  # A queue of orders at a given price level
type Level = tuple[int, OrderQueue]  # (total_quantity, order_id_queue)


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
class AlgoOrder(OrderWithId):
    filled_size: int
    direction: MessageDirection
    state: OrderState
    queue_position: int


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


@dataclass(slots=True, frozen=True)
class VisibleMarketState:
    algo_order_snapshot: Snapshot
    combined_snapshot: Snapshot
    pnl: int


@dataclass(slots=True, frozen=True)
class QueuePositionDelta:
    side: MessageDirection
    price: Price
    delta: int
    start_queue_position: int


@dataclass(slots=True, frozen=True)
class HistoricalOrderExecution:
    direction: MessageDirection
    price: Price
    executed_size: int
    queue_position: int


@dataclass(slots=True, frozen=True)
class ExecutedOrderReport:
    order_id: OrderId
    filled_size: int
    cummulated_filled_size: int
    order_state: OrderState
