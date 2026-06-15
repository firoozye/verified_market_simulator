from dataclasses import dataclass, field
from datetime import timedelta

from src.market.algo_order_book import AlgoOrderBook
from src.market.algo_stats import Pnl
from src.market.matching import MatchingEngine
from src.models.models import Message, Snapshot, VisibleMarketState


@dataclass(slots=True, frozen=False)
class MarketState:
    algo_order_book: AlgoOrderBook
    algo_waiting_messages: tuple[Message, ...]
    latest_market_snapshot: Snapshot


@dataclass(slots=True, frozen=False)
class Market:
    market_state: MarketState = field(
        default_factory=lambda: MarketState(
            AlgoOrderBook(stats=Pnl()), tuple(), Snapshot(tuple(), tuple())
        )
    )
    algo_latency: timedelta = timedelta(seconds=2)
    running: bool = True

    def is_running(self) -> bool:
        return self.running

    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_order_book = self.market_state.algo_order_book
        snapshot = self.market_state.latest_market_snapshot
        combined_snapshot = MatchingEngine.combine_with_snapshot(
            algo_order_book, snapshot
        )
        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_order_snapshot=algo_order_book.get_immutable_snapshot(),
            pnl=algo_order_book.stats.pnl,
        )

    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
