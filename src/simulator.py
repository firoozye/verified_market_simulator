from datetime import datetime

from src.decorators import pure
from src.market import Market
from src.models import Snapshot, PartialMessage
from src.matching import MatchingEngine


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
    ) -> tuple["Market", list[int]]:
        current_algo_order_book = market.algo_order_book

        for event in events:
            current_algo_order_book = current_algo_order_book.add_new_message(
                event.to_message(now)
            )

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
        )
