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
from src.market.algo_metrics import AlgorithmPerformanceMetrics
from src.market.execution_book import ExecutionBook
from src.market_bar import MarketBar
from src.models.models import EventType, Message, PartialMessage, Snapshot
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

execution_book = ExecutionBook()
algorithm = MeanReversionStrategy()
user_state = MeanReversionState()
initial_budget: int = usd_to_market_representation(100_000)
algorithm_risk_state = AlgorithmRiskState(
    stats=RiskStats(initial_budget),
    metrics=AlgorithmPerformanceMetrics(
        _initial_budget=initial_budget, _algo_bugdet=initial_budget
    ),
)
market_bar: MarketBar | None = None

with Streamer(
    Path(args.orderbook_path),
    Path(args.messages_path),
) as s:
    first_data = s.get_next()
    next_data = s.get_next()
    if first_data is None or next_data is None:
        raise Exception("No initial data???")

    initial_snapshot, first_message = first_data
    execution_book = execution_book.initialize_from_snapshot(initial_snapshot)

    heappush(
        event_queue,
        SnapshotEvent(
            snapshot=next_data[0], message=next_data[1], time=next_data[1].time
        ),
    )
    heappush(event_queue, AlgorithmWakeUpEvent(time=first_message.time))

    while len(event_queue) > 0:
        event = heappop(event_queue)

        match event:
            case SnapshotEvent(snapshot=snapshot, message=message, time=time):
                execution_book, fills = execution_book.process_new_market_message(
                    message
                )

                if fills:
                    user_state, algorithm_risk_state = (
                        algorithm.internal_on_fill_reports(
                            user_state,
                            list(fills),
                            algorithm_risk_state,
                        )
                    )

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
                            execution_book.get_market_state(1),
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
                all_fills = []
                cancelled_orders = []

                # We need to process partial messages
                for partial_msg in messages:
                    execution_book, new_fills = execution_book.process_new_algo_message(
                        partial_msg.to_message(time)
                    )
                    all_fills.extend(new_fills)

                    if (
                        partial_msg.event_type == EventType.CANCEL
                        or partial_msg.event_type == EventType.DELETE
                    ):
                        cancelled_orders.append(partial_msg.order_id)

                user_state, algorithm_risk_state = algorithm.internal_on_fill_reports(
                    user_state,
                    all_fills,
                    algorithm_risk_state,
                )
                user_state, algorithm_risk_state = (
                    algorithm.internal_on_cancelled_order(
                        user_state, cancelled_orders, algorithm_risk_state
                    )
                )

                visible_state = execution_book.get_market_state(1)
                best_bid = (
                    visible_state.combined_snapshot.bids[0].price
                    if visible_state.combined_snapshot.bids
                    else 0
                )

                pnl_usd = format_usd(
                    market_representation_to_usd(
                        algorithm_risk_state.stats.capital
                        + algorithm_risk_state.stats.position * best_bid
                        - initial_budget
                        + execution_book.algo_order_book.pnl
                    )
                )
                print(
                    f"[{event.time}] PnL: {pnl_usd} | "
                    f"Pos: {algorithm_risk_state.stats.position}"
                )
            case _:
                raise Exception("Event not subclassed???")

    pass
