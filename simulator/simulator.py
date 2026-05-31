from datetime import datetime, timedelta
from simulator.models import MarketState, Snapshot, TimedAlgorithmEvent

class Simulator:
    def is_running(self) -> bool:
        # Do we need this?
        pass

    def process_snapshot(self, now: datetime, snapshot: Snapshot) -> None:
        pass

    def get_market_state(self) -> MarketState:
        pass

    def schedule_algorithm_event(self, event: list[TimedAlgorithmEvent]) -> None:
        pass

    def process_due_algorithm_events(self, now: datetime) -> None:
        pass

    def tick_size(self) -> timedelta:
        pass