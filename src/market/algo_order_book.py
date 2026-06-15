from dataclasses import dataclass

from src.market.algo_stats import Pnl
from src.models.order_book import OrderBook


@dataclass(slots=True, frozen=True)
class AlgoOrderBook(OrderBook[Pnl]):
    pass
