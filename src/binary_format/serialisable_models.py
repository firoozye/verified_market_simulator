from dataclasses import dataclass
from enum import Enum, IntEnum


class EventType(IntEnum):
    UNKNOWN = 0
    SUBMIT_ORDER = 1
    CANCEL = 2
    DELETE = 3
    EXECUTE_VISIBLE = 4
    EXECUTE_HIDDEN = 5
    CROSS_TRADE = 6
    TRADING_HALT = 7
    SUBMIT_IOC = 8


class MessageDirection(Enum):
    UNKNOWN = 0
    SELL = -1
    BUY = 1


@dataclass(slots=True, frozen=True)
class Order:
    id: int
    size: int
    price: int


@dataclass(slots=True, frozen=True)
class Message:
    event_type: EventType
    order: Order
    direction: MessageDirection
    time: int  # Total nanoseconds since midnight


@dataclass(slots=True, frozen=True)
class Snapshot:
    asks: tuple[Order, ...]
    bids: tuple[Order, ...]
