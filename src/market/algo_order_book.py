from dataclasses import dataclass

from src.models import OrderBook

from .algo_stats import Pnl


@dataclass(slots=True, frozen=True)
class AlgoOrderBook(OrderBook[Pnl]):
    pass
