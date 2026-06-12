from dataclasses import dataclass, field
from datetime import timedelta

from src.algo_order_book import AlgoOrderBook
from src.models import Snapshot, VisibleMarketState
from src.matching import MatchingEngine


@dataclass(slots=True, frozen=True)
class MarketState:
    algo_order_book: AlgoOrderBook
    latest_market_snapshot: Snapshot

@dataclass(slots=True, frozen=True)
class Market:
    market_state: MarketState = field(default_factory=lambda: MarketState(AlgoOrderBook(), Snapshot(tuple(), tuple())) )
   
    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_order_book = self.market_state.algo_order_book
        snapshot = self.market_state.latest_market_snapshot
        combined_snapshot = MatchingEngine.combine_with_snapshot(algo_order_book, snapshot)
        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_order_snapshot=algo_order_book.get_immutable_snapshot(),
            pnl=algo_order_book.pnl, 
        )

    
    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
