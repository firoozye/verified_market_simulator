from datetime import datetime, timedelta

from simulator.models import (
    MarketState,
    Message,
    MessageDirection,
    Snapshot,
    TimedAlgorithmEvent,
)


class Market:
    def __init__(self):
        self.marketState = MarketState(
            algoWaitingMessages=[], algoSnapshot=Snapshot([], [])
        )

    def is_running(self) -> bool:
        # Do we need this?
        pass

    def process_snapshot(self, now: datetime, snapshot: Snapshot) -> None:
        self.marketState.latestMarketSnapshot = snapshot

    def get_certain_depth(snapshot: Snapshot, depth: int):
        return Snapshot(
            [snapshot.asks[i] for i in range(depth)],
            [snapshot.bids[i] for i in range(depth)],
        )
        # this can be put into some utils class

    def get_market_state(self, depth: int) -> MarketState:
        return Market.get_certain_depth(self.marketState.latestMarketSnapshot, depth)

    def schedule_algorithm_event(self, event: list[TimedAlgorithmEvent]) -> None:
        pass

    def add_message_into_algo_snapshot(self, message: Message) -> None:
        # I do this now trivially, but technically we should do order mathcing
        # here, cause we want to see when algo trades with itself? Not sure yet
        if message.direction == MessageDirection.SELL:
            self.marketState.algoSnapshot.asks.append(message.order)
        else:
            self.marketState.algoSnapshot.bids.append(message.order)

    def update_algo_snapshot(self, now: datetime) -> None:
        for message in self.marketState.algoWaitingMessages:
            if message.time > now:
                continue
            self.add_message_into_algo_snapshot(message)

    def cross_snapshots(self):
        algo_snap = self.marketState.algoSnapshot
        market_snap = self.marketState.latestMarketSnapshot
        while (
            len(algo_snap.bids)
            and len(market_snap.asks)
            and algo_snap.bids[0].price >= market_snap.asks[0].price
        ):
            algo_snap.bids.pop(0)

        while (
            len(algo_snap.asks)
            and len(market_snap.bids)
            and algo_snap.asks[0].price <= market_snap.bids[0].price
        ):
            algo_snap.asks.pop(0)

    def process_due_algorithm_events(self, now: datetime) -> None:
        self.update_algo_snapshot(now)
        self.cross_snapshots()

    def tick_size(self) -> timedelta:
        pass
