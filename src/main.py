from dataclasses import dataclass, field
from datetime import datetime, timedelta
from heapq import heappop, heappush
from itertools import count
from pathlib import Path

from src.algorithm import STARTING_BUDGET, MeanReversionAlgorithm
from src.market import Market
from src.market_bar import MarketBar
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
class AlgorithmWakeUpEvent(Event):
    priority: int = 5


@dataclass(slots=True, frozen=True, kw_only=True)
class AlgorithmActionsEvent(Event):
    messages: list[PartialMessage]
    priority: int = 4


# If set to 0 then algorithm will run on every tick
ALGORITHM_WAKEUP_PERIOD = timedelta(seconds=0)
ALGORITHM_LATENCY = timedelta(microseconds=5)
has_market_updated_since_algo = False
event_queue: list[Event] = []

market = Market()
algorithm = MeanReversionAlgorithm(20)
filled_orders: list[int] = []
market_bar: MarketBar | None = None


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
    heappush(event_queue, AlgorithmWakeUpEvent(time=snapshot[1].time))

    while len(event_queue) > 0:
        event = heappop(event_queue)

        match event:
            case SnapshotEvent(snapshot=snapshot, message=message, time=time):
                market = Simulator.process_snapshot(market, time, snapshot)

                if market_bar is not None:
                    market_bar = market_bar.add_new_message(message)
                else:
                    market_bar = MarketBar.create_from_message(message)

                next_snapshot = s.get_next()
                if next_snapshot is not None:
                    has_market_updated_since_algo = True
                    heappush(
                        event_queue,
                        SnapshotEvent(
                            snapshot=next_snapshot[0],
                            message=next_snapshot[1],
                            time=next_snapshot[1].time,
                        ),
                    )
                    if ALGORITHM_WAKEUP_PERIOD == timedelta(0):
                        if next_snapshot[1].time != time:
                            heappush(
                                event_queue,
                                AlgorithmWakeUpEvent(time=time),
                            )
                else:
                    print("Out of data")
                    event_queue = []
            case AlgorithmWakeUpEvent(time=time):
                if has_market_updated_since_algo:
                    has_market_updated_since_algo = False

                    messages = algorithm.process(
                        time, market.get_market_state(1), filled_orders, market_bar
                    )
                    heappush(
                        event_queue,
                        AlgorithmActionsEvent(
                            time=time + ALGORITHM_LATENCY, messages=messages
                        ),
                    )
                    filled_orders = []
                    market_bar = None

                if ALGORITHM_WAKEUP_PERIOD != timedelta(0):
                    heappush(
                        event_queue,
                        AlgorithmWakeUpEvent(time=time + ALGORITHM_WAKEUP_PERIOD),
                    )
            case AlgorithmActionsEvent(time=time, messages=messages):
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
