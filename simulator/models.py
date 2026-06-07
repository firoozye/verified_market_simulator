from dataclasses import dataclass
from datetime import datetime
from enum import Enum

from algoMarketOrders import algoMarketOrders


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
    id: int
    size: int
    price: int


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
class PortfolioState:
    cash: float = 0.0
    position: int = 0



@dataclass(slots=True, frozen=True)
class Message:
    time: datetime
    event_type: EventType
    order_id: int
    order: Order
    direction: MessageDirection


@dataclass(slots=True, frozen=True)
class Snapshot:
    asks: tuple[Order, ...]
    bids: tuple[Order, ...]

    def get_certain_depth(self, depth: int) -> "Snapshot":
        return Snapshot(asks=self.asks[:depth], bids=self.bids[:depth])



@dataclass(slots=True, frozen=True)
class AlgorithmFeedback:
    orders_executed: list[AlgoOrder]
    portfolio_state: PortfolioState
    pass



@dataclass(slots=True, frozen=False)
class MarketState:
    feedback: AlgorithmFeedback
    latestMarketSnapshot: Snapshot


@dataclass(slots=True, frozen=False)
class AlgorithmEvent:
    buy: MessageDirection
    size: int
    price: float


@dataclass(slots=True, frozen=True)
class TimedAlgorithmEvent:
    time: datetime
    event: AlgorithmEvent
