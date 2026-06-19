from argparse import ArgumentParser
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from heapq import heappop, heappush
from itertools import count
from pathlib import Path

from src.algorithm import (
    AlgorithmRiskState,
    MeanReversionState,
    MeanReversionStrategy,
    RiskStats,
)
from src.helpers import (
    format_usd,
    market_representation_to_usd,
    usd_to_market_representation,
)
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


parser = ArgumentParser(prog="Market Simulator")
parser.add_argument(
    "-o", "--orderbook-path", required=True, help="Path to the orderbook csv"
)
parser.add_argument(
    "-m", "--messages-path", required=True, help="Path to the messages csv"
)
args = parser.parse_args()

# If set to 0 then algorithm will run on every tick
ALGORITHM_WAKEUP_PERIOD = timedelta(seconds=1)
ALGORITHM_LATENCY = timedelta(microseconds=5)
has_market_updated_since_algo = False
event_queue: list[Event] = []

market = Market()
algorithm = MeanReversionStrategy()
user_state = MeanReversionState()
initial_budget: int = usd_to_market_representation(100_000)
algorithm_risk_state = AlgorithmRiskState(RiskStats(initial_budget))
market_bar: MarketBar | None = None

with Streamer(
    Path(args.orderbook_path),
    Path(args.messages_path),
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

                    messages, user_state, algorithm_risk_state = (
                        algorithm.internal_process(
                            user_state,
                            market.get_market_state(1),
                            algorithm_risk_state,
                            market_bar,
                            time,
                        )
                    )
                    heappush(
                        event_queue,
                        AlgorithmActionsEvent(
                            time=time + ALGORITHM_LATENCY, messages=messages
                        ),
                    )
                    market_bar = None

                if ALGORITHM_WAKEUP_PERIOD != timedelta(0):
                    heappush(
                        event_queue,
                        AlgorithmWakeUpEvent(time=time + ALGORITHM_WAKEUP_PERIOD),
                    )
            case AlgorithmActionsEvent(time=time, messages=messages):
                market, filled_orders, cancelled_orders = (
                    Simulator.process_algorithm_events(market, messages, time)
                )
                user_state, algorithm_risk_state = algorithm.internal_on_filled_orders(
                    user_state, filled_orders, algorithm_risk_state
                )
                user_state, algorithm_risk_state = (
                    algorithm.internal_on_cancelled_order(
                        user_state, cancelled_orders, algorithm_risk_state
                    )
                )

                print(
                    format_usd(
                        market_representation_to_usd(
                            algorithm_risk_state.stats.capital
                            + algorithm_risk_state.stats.position
                            * market.get_market_state(1).combined_snapshot.bids[0].price
                            - initial_budget
                        )
                    )
                )
            case _:
                raise Exception("Event not subclassed???")

    pass
