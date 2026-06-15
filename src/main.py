from dataclasses import dataclass, field
from datetime import datetime, timedelta
from heapq import heappop, heappush
from itertools import count
from pathlib import Path

from src.algorithm import STARTING_BUDGET, MeanReversionAlgorithm
from src.market import Market
from src.models import Message, PartialMessage, Snapshot
from src.simulator import Simulator
from src.streamer import Streamer

event_counter = count()


@dataclass(slots=True, frozen=True, kw_only=True)
class Event:
    time: datetime
    priority: int = 3

    _id: int = field(
        default_factory=lambda: next(event_counter), init=False, compare=False
    )

    def __lt__(self, other: "Event"):
        # time -> priority -> age
        if self.time != other.time:
            return self.time < other.time
        if self.priority != other.priority:
            return self.priority < other.priority
        return self._id < other._id


@dataclass(slots=True, frozen=True, kw_only=True)
class SnapshotEvent(Event):
    snapshot: Snapshot
    message: Message


@dataclass(slots=True, frozen=True, kw_only=True)
class AlgorithmWakeUp(Event):
    priority: int = 2


@dataclass(slots=True, frozen=True, kw_only=True)
class AlgorithmActions(Event):
    messages: list[PartialMessage]
    priority: int = 2


ALGORITHM_WAKEUP_PERIOD = timedelta(seconds=1)
ALGORITHM_LATENCY = timedelta(microseconds=5)
has_market_updated_since_algo = False
event_queue: list[Event] = []

market = Market()
algorithm = MeanReversionAlgorithm(20)
filled_orders: list[int] = []


with Streamer(
    Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
    Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
) as s:
    snapshot = s.get_next()
    if snapshot is None:
        raise Exception("No initial data???")
    heappush(
        event_queue,
        SnapshotEvent(snapshot=snapshot[0], message=snapshot[1], time=snapshot[1].time),
    )
    heappush(event_queue, AlgorithmWakeUp(time=snapshot[1].time))

    while len(event_queue) > 0:
        event = heappop(event_queue)

        match event:
            case SnapshotEvent(snapshot=snapshot, message=message, time=time):
                market = Simulator.process_snapshot(market, time, snapshot)

                snapshot = s.get_next()
                if snapshot is not None:
                    has_market_updated_since_algo = True
                    heappush(
                        event_queue,
                        SnapshotEvent(
                            snapshot=snapshot[0],
                            message=snapshot[1],
                            time=snapshot[1].time,
                        ),
                    )
                else:
                    print("Out of data")
                    event_queue = []
            case AlgorithmWakeUp(time=time):
                if has_market_updated_since_algo:
                    has_market_updated_since_algo = False

                    messages = algorithm.process(
                        time, market.get_market_state(1), filled_orders
                    )
                    heappush(
                        event_queue,
                        AlgorithmActions(
                            time=time + ALGORITHM_LATENCY, messages=messages
                        ),
                    )
                    filled_orders = []

                heappush(
                    event_queue,
                    AlgorithmWakeUp(
                        time=time + ALGORITHM_WAKEUP_PERIOD - ALGORITHM_LATENCY
                    ),
                )
            case AlgorithmActions(time=time, messages=messages):
                market, f = Simulator.process_algorithm_events(market, messages, time)
                filled_orders += f

                print(
                    market.get_market_state(1).pnl
                    + algorithm.position_cnt
                    * market.get_market_state(1).combined_snapshot.bids[0].price
                    + algorithm.budget
                    - STARTING_BUDGET * 10000
                )
            case _:
                raise Exception("Event not subclassed???")

    pass
