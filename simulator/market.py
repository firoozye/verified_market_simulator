from dataclasses import dataclass
from datetime import datetime, timedelta

from simulator.algo_order_book import AlgoOrderBook
from simulator.models import Message,  Snapshot, VisibleMarketState
from simulator.matching import MatchingEngine


@dataclass(slots=True, frozen=False)
class MarketState:
    algo_orders: AlgoOrderBook
    algo_waiting_messages: tuple[Message, ...]
    latest_market_snapshot: Snapshot

@dataclass(slots=True, frozen=False)
class Market:
    market_state: MarketState = MarketState(AlgoOrderBook(), (), Snapshot((), ()))
    algo_latency: timedelta = timedelta(seconds=2)
    running: bool = True
    
    
    def is_running(self) -> bool:
        return self.running

   
    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_orders = self.market_state.algo_orders
        snapshot = self.market_state.latest_market_snapshot
        combined_snapshot = MatchingEngine.combine_with_snapshot(algo_orders, snapshot)
        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_orders=algo_orders.get_immutable_snapshot(),
            pnl=algo_orders.pnl, 
        )

    
    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
