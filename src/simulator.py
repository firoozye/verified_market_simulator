from datetime import datetime, timedelta

from src.clock import Clock
from src.decorators import pure
from src.market.market import Market, MarketState
from src.market.matching import MatchingEngine
from src.models.models import Message, PartialMessage, Snapshot


class Simulator:
    @staticmethod
    @pure
    def process_snapshot(market: Market, _: datetime, snapshot: Snapshot) -> Market:
        return Market(
            market_state=MarketState(
                algo_order_book=market.market_state.algo_order_book,
                algo_waiting_messages=market.market_state.algo_waiting_messages,
                latest_market_snapshot=snapshot,
            ),
            algo_latency=market.algo_latency,
            running=market.running,
        )

    @staticmethod
    @pure
    def schedule_algorithm_event(
        market: Market, events: list[PartialMessage], now: datetime
    ) -> "Market":
        return Market(
            market_state=MarketState(
                algo_order_book=market.market_state.algo_order_book,
                algo_waiting_messages=market.market_state.algo_waiting_messages
                + tuple(
                    partial_message.to_message(now + market.algo_latency)
                    for partial_message in events
                ),
                latest_market_snapshot=market.market_state.latest_market_snapshot,
            ),
            algo_latency=market.algo_latency,
            running=market.running,
        )

    @staticmethod
    @pure
    def process_due_algorithm_events(
        market: Market, now: datetime
    ) -> tuple["Market", list[int]]:
        remaining_messages: list[Message] = []
        current_algo_order_book = market.market_state.algo_order_book
        for message in market.market_state.algo_waiting_messages:
            if message.time <= now:
                current_algo_order_book = current_algo_order_book.add_new_message(
                    message
                )
            else:
                remaining_messages.append(message)

        current_algo_order_book, filled_orders, pnl = (
            MatchingEngine.cross_with_market_snapshot(
                current_algo_order_book, market.market_state.latest_market_snapshot
            )
        )
        return (
            Market(
                market_state=MarketState(
                    algo_order_book=current_algo_order_book,
                    algo_waiting_messages=tuple(remaining_messages),
                    latest_market_snapshot=market.market_state.latest_market_snapshot,
                ),
                algo_latency=market.algo_latency,
                running=market.running,
            ),
            filled_orders,
        )

    @staticmethod
    def advance_clock(clock: Clock, delta: timedelta) -> Clock:
        return Clock(time=clock.time + delta)
