import heapq

from simulator.models import Message, MessageDirection, OrderWithId, Snapshot


# so this can be extended later to actually do order
# matching on the orders from the algorithm
class AlgoMarketOrders:
    def __init__(self):
        self.bids: list[OrderWithId] = []
        self.asks: list[OrderWithId] = []
        self.pnl: int = 0

    def add_new_message(self, message: Message) -> None:
        # for now lets assume you can only have type of event that is put order
        # impleent other types of messages
        order_with_id = OrderWithId(
            size=message.order.size,
            price=message.order.price,
            order_id=message.order_id,
        )
        if message.direction == MessageDirection.SELL:
            self.asks.append(order_with_id)
        else:
            self.bids.append(order_with_id)

    def helper_to_enforce_ordering(self) -> None:
        self.asks.sort(key=lambda x: (x.price, x.size))
        self.bids.sort(key=lambda x: (-x.price, x.size))

    def cross_with_market_snapshot(self, snapshot: Snapshot) -> list[int]:
        self.helper_to_enforce_ordering()
        filled_orders_ids: list[int] = []

        while len(self.asks) > 0 and self.asks[0].price <= snapshot.bids[0].price:
            filled_order = self.asks.pop(0)
            self.pnl += filled_order.price * filled_order.size
            filled_orders_ids.append(filled_order.order_id)

        while len(self.bids) > 0 and self.bids[0].price >= snapshot.asks[0].price:
            filled_order = self.bids.pop(0)
            self.pnl -= filled_order.price * filled_order.size
            filled_orders_ids.append(filled_order.order_id)

        return filled_orders_ids

    def combine_with_snapshot(self, snapshot: Snapshot) -> Snapshot:
        self.helper_to_enforce_ordering()
        new_asks = heapq.merge(self.asks, snapshot.asks, key=lambda order: order.price)
        new_bids = heapq.merge(self.bids, snapshot.bids, key=lambda order: -order.price)
        # this snapshot includes both Order and OrderWithId, technically it makes no difference,
        # but I can map it later to be only Order if it does.
        return Snapshot(asks=tuple(new_asks), bids=tuple(new_bids))

    def get_immutable_snapshot(self) -> Snapshot:
        # this includes OrderWithId
        return Snapshot(asks=tuple(self.asks), bids=tuple(self.bids))
