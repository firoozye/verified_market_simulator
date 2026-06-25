import bisect
from dataclasses import dataclass, field, replace

from sortedcontainers import SortedDict

from src.decorators import invariant
from src.models.models import (
    AlgoOrder,
    ExecutedOrderReport,
    HistoricalOrderExecution,
    Message,
    MessageDirection,
    Order,
    OrderState,
    Price,
    QueuePositionDelta,
    Snapshot,
)

# A data structure representing the order book formed by the alorithm's orders,
# and the PnL from those orders.


type AlgoOrderqueue = tuple[
    AlgoOrder, ...
]  # A queue of algo orders at a given price level
# sorted by queue position in ascending order.
# The first element in the tuple is the order with the lowest queue position,
# #and the last element is the order with the highest queue position.


@dataclass(slots=True, frozen=False)
class AlgoOrderBook:
    bids: SortedDict[Price, AlgoOrderqueue] = field(default_factory=SortedDict)  # pyright: ignore[reportInvalidTypeArguments]
    asks: SortedDict[Price, AlgoOrderqueue] = field(default_factory=SortedDict)  # pyright: ignore[reportInvalidTypeArguments]
    pnl: int = 0

    @invariant("Maintains a queue position sorted list of bids and asks")
    def add_new_message(self, message: Message, queue_position: int) -> "AlgoOrderBook":
        # for now lets assume you can only have type of event that is put order
        # impleent other types of messages
        order_with_id = AlgoOrder(
            size=message.order.size,
            price=message.order.price,
            order_id=message.order_id,
            filled_size=0,
            direction=message.direction,
            state=OrderState.OPEN,
            queue_position=queue_position,
        )
        if message.direction == MessageDirection.SELL:
            level = self.asks.get(message.order.price, tuple())
            new_list = list(level)
            bisect.insort(
                new_list, order_with_id, key=lambda x: (x.queue_position, x.order_id)
            )
            return AlgoOrderBook(
                asks=SortedDict({**self.asks, message.order.price: tuple(new_list)}),
                bids=self.bids,
                pnl=self.pnl,
            )
        else:
            level = self.bids.get(message.order.price, tuple())
            new_list = list(level)
            bisect.insort(
                new_list, order_with_id, key=lambda x: (x.queue_position, x.order_id)
            )
            return AlgoOrderBook(
                bids=SortedDict({**self.bids, message.order.price: tuple(new_list)}),
                asks=self.asks,
                pnl=self.pnl,
            )

    def apply_queue_position_delta(self, delta: QueuePositionDelta) -> "AlgoOrderBook":
        if delta.side == MessageDirection.SELL:
            if delta.price in self.asks:
                level = self.asks[delta.price]
                new_level = []
                for order in level:
                    if order.queue_position >= delta.start_queue_position:
                        # Rebase to the execution start boundary so partial overlaps
                        # cannot overshoot into invalid negative/front positions.
                        new_queue_position = max(
                            delta.start_queue_position,
                            order.queue_position + delta.delta,
                        )
                        new_order = replace(order, queue_position=new_queue_position)
                        new_level.append(new_order)
                    else:
                        new_level.append(order)
                return AlgoOrderBook(
                    asks=SortedDict({**self.asks, delta.price: tuple(new_level)}),
                    bids=self.bids,
                    pnl=self.pnl,
                )

            return self
        else:
            if delta.price in self.bids:
                level = self.bids[delta.price]
                new_level = []
                for order in level:
                    if order.queue_position >= delta.start_queue_position:
                        # Rebase to the execution start boundary so partial overlaps
                        # cannot overshoot into invalid negative/front positions.
                        new_queue_position = max(
                            delta.start_queue_position,
                            order.queue_position + delta.delta,
                        )
                        new_order = replace(order, queue_position=new_queue_position)
                        new_level.append(new_order)
                    else:
                        new_level.append(order)
                return AlgoOrderBook(
                    bids=SortedDict({**self.bids, delta.price: tuple(new_level)}),
                    asks=self.asks,
                    pnl=self.pnl,
                )

            return self

    def cancel_order(self, message: Message) -> "AlgoOrderBook":
        # partial reduction of order_size
        if message.direction == MessageDirection.SELL:
            if message.order.price in self.asks:
                level = self.asks[message.order.price]
                new_level = []
                for order in level:
                    if order.order_id == message.order_id:
                        new_order = replace(
                            order,
                            size=max(
                                0, order.size - order.filled_size - message.order.size
                            ),
                        )
                        if new_order.size > 0:
                            new_level.append(new_order)
                    else:
                        new_level.append(order)
                return AlgoOrderBook(
                    asks=SortedDict(
                        {**self.asks, message.order.price: tuple(new_level)}
                    ),
                    bids=self.bids,
                    pnl=self.pnl,
                )
        else:
            if message.order.price in self.bids:
                level = self.bids[message.order.price]
                new_level = []
                for order in level:
                    if order.order_id == message.order_id:
                        new_order = replace(
                            order,
                            size=max(
                                0, order.size - order.filled_size - message.order.size
                            ),
                        )
                        if new_order.size > 0:
                            new_level.append(new_order)
                    else:
                        new_level.append(order)
                return AlgoOrderBook(
                    bids=SortedDict(
                        {**self.bids, message.order.price: tuple(new_level)}
                    ),
                    asks=self.asks,
                    pnl=self.pnl,
                )

        return self

    def delete_order(self, message: Message) -> "AlgoOrderBook":
        if message.direction == MessageDirection.SELL:
            if message.order.price in self.asks:
                level = self.asks[message.order.price]
                new_level = [
                    order for order in level if order.order_id != message.order_id
                ]
                return AlgoOrderBook(
                    asks=SortedDict(
                        {**self.asks, message.order.price: tuple(new_level)}
                    ),
                    bids=self.bids,
                    pnl=self.pnl,
                )
        else:
            if message.order.price in self.bids:
                level = self.bids[message.order.price]
                new_level = [
                    order for order in level if order.order_id != message.order_id
                ]
                return AlgoOrderBook(
                    bids=SortedDict(
                        {**self.bids, message.order.price: tuple(new_level)}
                    ),
                    asks=self.asks,
                    pnl=self.pnl,
                )

        return self

    def match_with_market_execution(
        self, executed_order: HistoricalOrderExecution
    ) -> tuple["AlgoOrderBook", tuple[ExecutedOrderReport, ...]]:
        # We match the historical execution with algo orders
        # that would have been executed based on queue position and size.
        exec_start = executed_order.queue_position
        exec_end = exec_start + executed_order.executed_size
        used_size = 0

        target_dict = (
            self.asks
            if executed_order.direction == MessageDirection.SELL
            else self.bids
        )
        if executed_order.price not in target_dict:
            return self, tuple()

        level = target_dict[executed_order.price]
        new_level = []
        executed_reports = []

        for order in level:
            algo_remaining = order.size - order.filled_size
            algo_start = order.queue_position
            algo_end = algo_start + algo_remaining

            overlap_qty = max(0, min(exec_end, algo_end) - max(exec_start, algo_start))

            if overlap_qty > 0 and used_size < executed_order.executed_size:
                overlap_qty = min(overlap_qty, executed_order.executed_size - used_size)
                new_filled_size = order.filled_size + overlap_qty
                used_size += overlap_qty
                new_order = replace(
                    order,
                    filled_size=new_filled_size,
                    state=OrderState.FILLED
                    if new_filled_size == order.size
                    else OrderState.PARTIALLY_FILLED,
                )
                if new_filled_size < order.size:
                    new_level.append(new_order)
                executed_reports.append(
                    ExecutedOrderReport(
                        order_id=order.order_id,
                        filled_size=overlap_qty,
                        cummulated_filled_size=new_filled_size,
                        order_state=OrderState.FILLED
                        if new_filled_size == order.size
                        else OrderState.PARTIALLY_FILLED,
                    )
                )
            else:
                new_level.append(order)

        if executed_order.direction == MessageDirection.SELL:
            return AlgoOrderBook(
                asks=SortedDict({**self.asks, executed_order.price: tuple(new_level)}),
                bids=self.bids,
                pnl=self.pnl,
            ), tuple(executed_reports)
        else:
            return AlgoOrderBook(
                bids=SortedDict({**self.bids, executed_order.price: tuple(new_level)}),
                asks=self.asks,
                pnl=self.pnl,
            ), tuple(executed_reports)

    def get_immutable_snapshot(self) -> Snapshot:
        asks = []
        for p, level in self.asks.items():
            level_size = sum(o.size - o.filled_size for o in level)
            if level_size > 0:
                asks.append(Order(size=level_size, price=p))
        bids = []
        for p, level in reversed(self.bids.items()):
            level_size = sum(o.size - o.filled_size for o in level)
            if level_size > 0:
                bids.append(Order(size=level_size, price=p))
        return Snapshot(asks=tuple(asks), bids=tuple(bids))
