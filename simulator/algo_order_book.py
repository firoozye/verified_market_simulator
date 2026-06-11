import bisect
from dataclasses import dataclass

from simulator.models import Message, MessageDirection, OrderWithId, Snapshot
from simulator.decorators import invariant

#A data structure representing the order book formed by the alorithm's orders, and the PnL from those orders. 
@dataclass(slots=True, frozen=False)
class AlgoOrderBook:
    bids: tuple[OrderWithId, ...] = ()
    asks: tuple[OrderWithId, ...] = ()
    pnl: int = 0

    @invariant("Maintains a sorted list of bids and asks")
    def add_new_message(self, message: Message) -> "AlgoOrderBook":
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
            return AlgoOrderBook(bids=self.bids, asks=tuple(new_list), pnl=self.pnl)
        else:
            new_list = list(self.bids)
            bisect.insort(new_list, order_with_id, key=lambda x: (-x.price, x.size))
            return AlgoOrderBook(bids=tuple(new_list), asks=self.asks, pnl=self.pnl)




    def get_immutable_snapshot(self) -> Snapshot:
        # this includes OrderWithId
        return Snapshot(asks=tuple(self.asks), bids=tuple(self.bids))
