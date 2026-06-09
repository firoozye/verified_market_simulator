from dataclasses import dataclass
from datetime import datetime, timedelta

from simulator.algoMarketOrders import AlgoMarketOrders
from simulator.models import Message, PartialMessage, Snapshot, VisibleMarketState


@dataclass(slots=True, frozen=False)
class MarketState:
    algoOrders: AlgoMarketOrders
    algoWaitingMessages: list[Message]
    latestMarketSnapshot: Snapshot


class Market:
    def __init__(self):
        self.marketState = MarketState(AlgoMarketOrders(), [], Snapshot((), ()))
        self.algoLatency = timedelta(seconds=2)
        # tbh I don't know how to do it otherwise, to fill it with default values
        pass

    def is_running(self) -> bool:
        return True

    def process_snapshot(self, now: datetime, snapshot: Snapshot) -> None:
        self.marketState.latestMarketSnapshot = snapshot

    def get_market_state(self, depth: int) -> VisibleMarketState:
        algoOrders = self.marketState.algoOrders
        snapshot = self.marketState.latestMarketSnapshot
        return VisibleMarketState(
            combinedSnapshot=algoOrders.combine_with_snapshot(
                snapshot
            ).get_certain_depth(depth),
            algoOrders=algoOrders.get_immutable_snapshot(),
            pnl=algoOrders.pnl,
        )

    def schedule_algorithm_event(
        self, event: list[PartialMessage], now: datetime
    ) -> None:
        delta = self.algoLatency
        for partialMessage in event:
            message = partialMessage.to_message(now + delta)
            self.marketState.algoWaitingMessages.append(message)

    def process_due_algorithm_events(self, now: datetime) -> list[int]:
        remaining_messages: list[Message] = []
        for message in self.marketState.algoWaitingMessages:
            if message.time <= now:
                self.marketState.algoOrders.add_new_message(message)
            else:
                remaining_messages.append(message)
        self.marketState.algoWaitingMessages = remaining_messages

        algoOrders = self.marketState.algoOrders
        filledOrders = algoOrders.cross_with_market_snapshot(
            self.marketState.latestMarketSnapshot
        )
        return filledOrders

    def tick_size(self) -> timedelta:
        return timedelta(seconds=1)
