from dataclasses import dataclass
from datetime import datetime, timedelta

from simulator.algo_market_orders import AlgoMarketOrders
from simulator.models import Message, PartialMessage, Snapshot, VisibleMarketState


@dataclass(slots=True, frozen=False)
class MarketState:
    algo_orders: AlgoMarketOrders
    algo_waiting_messages: list[Message]
    latest_market_snapshot: Snapshot


class Market:
    def __init__(self):
        self.market_state: MarketState = MarketState(AlgoMarketOrders(), [], Snapshot((), ()))
        self.algo_latency: timedelta = timedelta(seconds=2)
        # tbh I don't know how to do it otherwise, to fill it with default values
        pass

    def is_running(self) -> bool:
        return True

    def process_snapshot(self, _: datetime, snapshot: Snapshot) -> None:
        self.market_state.latest_market_snapshot = snapshot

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
        self, event: list[PartialMessage], now: datetime
    ) -> None:
        delta = self.algo_latency
        for partial_message in event:
            message = partial_message.to_message(now + delta)
            self.market_state.algo_waiting_messages.append(message)

    def process_due_algorithm_events(self, now: datetime) -> list[int]:
        remaining_messages: list[Message] = []
        for message in self.market_state.algo_waiting_messages:
            if message.time <= now:
                self.market_state.algo_orders.add_new_message(message)
            else:
                remaining_messages.append(message)
        self.market_state.algo_waiting_messages = remaining_messages

        algo_orders = self.market_state.algo_orders
        filled_orders = algo_orders.cross_with_market_snapshot(
            self.market_state.latest_market_snapshot
        )
        return filled_orders

    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
