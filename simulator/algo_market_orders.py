import heapq
import bisect
from dataclasses import dataclass

from simulator.models import Message, MessageDirection, OrderWithId, Snapshot
from simulator.decorators import invariant

# so this can be extended later to actually do order
# matching on the orders from the algorithm
@dataclass(slots=True, frozen=False)
class AlgoMarketOrders:
    bids: tuple[OrderWithId, ...] = ()
    asks: tuple[OrderWithId, ...] = ()
    pnl: int = 0

    @invariant("Maintains a sorted list of bids and asks")
    def add_new_message(self, message: Message) -> "AlgoMarketOrders":
        # for now lets assume you can only have type of event that is put order
        # impleent other types of messages
        order_with_id = OrderWithId(
            size=message.order.size,
            price=message.order.price,
            order_id=message.order_id,
        )
        if message.direction == MessageDirection.SELL:
            new_list = list(self.asks)
            bisect.insort(new_list, order_with_id, key=lambda x: (x.price, x.size))
            return AlgoMarketOrders(bids=self.bids, asks=tuple(new_list), pnl=self.pnl)
        else:
            new_list = list(self.bids)
            bisect.insort(new_list, order_with_id, key=lambda x: (-x.price, x.size))
            return AlgoMarketOrders(bids=tuple(new_list), asks=self.asks, pnl=self.pnl)


    @invariant("Maintains a sorted list of bids and asks")
    def cross_with_market_snapshot(self, snapshot: Snapshot) -> tuple["AlgoMarketOrders", list[int], int]:
        # Instead of mutating self, we iterate and build the new state.
        
        
        remaining_asks = list(self.asks)
        remaining_bids = list(self.bids)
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

        new_state = AlgoMarketOrders(
            bids=tuple(remaining_bids),
            asks=tuple(remaining_asks),
            pnl=self.pnl + pnl_delta
        )
        
        return new_state, filled_orders_ids, pnl_delta

    def combine_with_snapshot(self, snapshot: Snapshot) -> Snapshot:
        new_asks = heapq.merge(self.asks, snapshot.asks, key=lambda order: order.price)
        new_bids = heapq.merge(self.bids, snapshot.bids, key=lambda order: -order.price)
        # this snapshot includes both Order and OrderWithId, technically it makes no difference,
        # but I can map it later to be only Order if it does.
        return Snapshot(asks=tuple(new_asks), bids=tuple(new_bids))

    def get_immutable_snapshot(self) -> Snapshot:
        # this includes OrderWithId
        return Snapshot(asks=tuple(self.asks), bids=tuple(self.bids))
