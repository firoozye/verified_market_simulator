import heapq

from src.decorators import pure
from src.market.algo_order_book import AlgoOrderBook
from src.market.algo_stats import Pnl
from src.models.models import Snapshot


class MatchingEngine:
    @staticmethod
    @pure
    def cross_with_market_snapshot(
        algo_order_book: AlgoOrderBook, snapshot: Snapshot
    ) -> tuple["AlgoOrderBook", list[int], int]:

        remaining_asks = list(algo_order_book.asks)
        remaining_bids = list(algo_order_book.bids)
        filled_orders_ids = []
        pnl_delta = 0

        # Note: still need to fix the infinite liquidity
        while remaining_asks and remaining_asks[0].price <= snapshot.bids[0].price:
            filled_order = remaining_asks.pop(0)
            pnl_delta += filled_order.price * filled_order.size
            filled_orders_ids.append(filled_order.order_id)

        while remaining_bids and remaining_bids[0].price >= snapshot.asks[0].price:
            filled_order = remaining_bids.pop(0)
            pnl_delta -= filled_order.price * filled_order.size
            filled_orders_ids.append(filled_order.order_id)

        new_state = AlgoOrderBook(
            bids=tuple(remaining_bids),
            asks=tuple(remaining_asks),
            stats=Pnl(algo_order_book.stats.pnl + pnl_delta),
        )

        return new_state, filled_orders_ids, pnl_delta

    @staticmethod
    @pure
    def combine_with_snapshot(
        algo_order_book: AlgoOrderBook, snapshot: Snapshot
    ) -> Snapshot:
        new_asks = heapq.merge(
            algo_order_book.asks, snapshot.asks, key=lambda order: order.price
        )
        new_bids = heapq.merge(
            algo_order_book.bids, snapshot.bids, key=lambda order: -order.price
        )
        # this snapshot includes both Order and OrderWithId, technically it makes no difference,
        # but I can map it later to be only Order if it does.
        return Snapshot(asks=tuple(new_asks), bids=tuple(new_bids))
