from dataclasses import dataclass

from src.market.algo_order_book import AlgoOrderBook
from src.market.algo_stats import Pnl
from src.market.matching import MatchingEngine
from src.models.models import Snapshot, VisibleMarketState


@dataclass(slots=True, frozen=True)
class Market:
    algo_order_book: AlgoOrderBook = AlgoOrderBook(Pnl())
    latest_market_snapshot: Snapshot = Snapshot(tuple(), tuple())

    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_order_book = self.algo_order_book
        snapshot = self.latest_market_snapshot
        combined_snapshot = MatchingEngine.combine_with_snapshot(
            algo_order_book, snapshot
        )
        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_order_snapshot=algo_order_book.get_immutable_snapshot(),
            pnl=algo_order_book.stats.pnl,
        )
