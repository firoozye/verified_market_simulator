from datetime import datetime

from src.decorators import pure
from src.market.market import Market
from src.market.matching import MatchingEngine
from src.models.models import EventType, PartialMessage, Snapshot


class Simulator:
    @staticmethod
    @pure
    def process_snapshot(market: Market, _: datetime, snapshot: Snapshot) -> Market:
        return Market(
            algo_order_book=market.algo_order_book,
            latest_market_snapshot=snapshot,
        )

    @staticmethod
    @pure
    def process_algorithm_events(
        market: Market, events: list[PartialMessage], now: datetime
    ) -> tuple["Market", list[int], list[int]]:
        current_algo_order_book = market.algo_order_book
        cancelled_orders: list[int] = []

        for event in events:
            current_algo_order_book = current_algo_order_book.add_new_message(
                event.to_message(now)
            )
            if event.event_type == EventType.CANCEL:
                cancelled_orders.append(event.order_id)

        current_algo_order_book, filled_orders, pnl = (
            MatchingEngine.cross_with_market_snapshot(
                current_algo_order_book, market.latest_market_snapshot
            )
        )
        return (
            Market(
                algo_order_book=current_algo_order_book,
                latest_market_snapshot=market.latest_market_snapshot,
            ),
            filled_orders,
            cancelled_orders,
        )
