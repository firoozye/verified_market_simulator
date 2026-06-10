from dataclasses import dataclass
from datetime import datetime, timedelta

from simulator.algo_market_orders import AlgoMarketOrders
from simulator.models import Message, PartialMessage, Snapshot, VisibleMarketState


@dataclass(slots=True, frozen=False)
class MarketState:
    algo_orders: AlgoMarketOrders
    algo_waiting_messages: tuple[Message, ...]
    latest_market_snapshot: Snapshot

@dataclass(slots=True, frozen=False)
class Market:

    market_state: MarketState = MarketState(AlgoMarketOrders(), (), Snapshot((), ()))
    algo_latency: timedelta = timedelta(seconds=2)
    running: bool = True
    # tbh I don't know how to do it otherwise, to fill it with default values
    
    def is_running(self) -> bool:
        return self.running

    def process_snapshot(self, _: datetime, snapshot: Snapshot) -> "Market":   
        return Market(
            market_state=MarketState(
                algo_orders=self.market_state.algo_orders,
                algo_waiting_messages=self.market_state.algo_waiting_messages,
                latest_market_snapshot=snapshot,
            ),
            algo_latency=self.algo_latency,
            running=self.running,
        )

    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_orders = self.market_state.algo_orders
        snapshot = self.market_state.latest_market_snapshot
        return VisibleMarketState(
            combined_snapshot=algo_orders.combine_with_snapshot(
                snapshot
            ).get_certain_depth(depth),
            algo_orders=algo_orders.get_immutable_snapshot(),
            pnl=algo_orders.pnl, 
        )

    def schedule_algorithm_event(
        self, events: list[PartialMessage], now: datetime
    ) -> "Market":
        return Market(
            market_state=MarketState(
                algo_orders=self.market_state.algo_orders,
                algo_waiting_messages=tuple(partial_message.to_message(now + self.algo_latency) for partial_message in events),
                latest_market_snapshot=self.market_state.latest_market_snapshot,
            ),
            algo_latency=self.algo_latency,
            running=self.running,
        )

    def process_due_algorithm_events(self, now: datetime) -> tuple["Market", list[int]]:
        remaining_messages: list[Message] = []
        current_algo_orders = self.market_state.algo_orders
        for message in self.market_state.algo_waiting_messages:
            if message.time <= now:
                current_algo_orders = current_algo_orders.add_new_message(message)
            else:
                remaining_messages.append(message)
        #self.market_state.algo_waiting_messages = remaining_messages

        
        current_algo_orders, filled_orders, pnl = current_algo_orders.cross_with_market_snapshot(
            self.market_state.latest_market_snapshot
        )
        return tuple(
            Market(
                market_state=MarketState(
                    algo_orders=current_algo_orders,
                    algo_waiting_messages=tuple(remaining_messages),
                    latest_market_snapshot=self.market_state.latest_market_snapshot,
                ),
                algo_latency=self.algo_latency,
                running=self.running,
            ),
            filled_orders,
        )

    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
