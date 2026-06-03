import heapq

from simulator.models import Message, MessageDirection, Snapshot


# so this can be extended later to actually do order
# mathcing on the orders from the algorithm
class algoMarketOrders:
    def __init__(self):
        self.bids = []
        self.asks = []

    def add_new_message(self, message: Message) -> None:
        # for now lets assume you can only have type of event that is put order
        if message.direction == MessageDirection.SELL:
            self.asks.append(message.order)
        else:
            self.bids.append(message.order)

    def helper_to_enforce_ordering(self) -> None:
        self.asks.sort(key=lambda x: (x.price, x.size))
        self.bids.sort(key=lambda x: (x.price, x.size))

    def cross_with_market_snapshot(self, snapshot: Snapshot) -> None:
        self.helper_to_enforce_ordering()
        while len(self.asks) > 0 and self.asks[0] <= snapshot.bids[0]:
            self.asks.pop(0)

        while len(self.bids) > 0 and self.bids[0] >= snapshot.asks[0]:
            self.bids.pop(0)

    def combine_with_snapshot(self, snapshot: Snapshot) -> Snapshot:
        self.helper_to_enforce_ordering()
        new_asks = heapq.merge(self.asks, snapshot.asks, key=lambda order: order.price)
        new_bids = heapq.merge(self.bids, snapshot.bids, key=lambda order: -order.price)
        return Snapshot(tuple(new_asks), tuple(new_bids))
