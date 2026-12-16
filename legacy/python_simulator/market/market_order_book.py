from dataclasses import dataclass, field

from sortedcontainers import SortedDict

from src.models.models import (
    EventType,
    Level,
    Message,
    MessageDirection,
    Order,
    OrderId,
    OrderWithId,
    Price,
    QueuePositionDelta,
    Snapshot,
)


@dataclass(slots=True, frozen=True)
class MarketOrderBook:
    orders: dict[OrderId, OrderWithId] = field(default_factory=dict)
    bids: SortedDict[Price, Level] = field(default_factory=SortedDict)  # pyright: ignore[reportInvalidTypeArguments]
    asks: SortedDict[Price, Level] = field(default_factory=SortedDict)  # pyright: ignore[reportInvalidTypeArguments]

    def to_snapshot(self) -> Snapshot:
        return Snapshot(
            bids=tuple(Order(level[0], price) for price, level in self.bids.items()),
            asks=tuple(Order(level[0], price) for price, level in self.asks.items()),
        )

    def get_next_queue_position(self, price: Price, direction: MessageDirection) -> int:
        if direction == MessageDirection.SELL:
            if price in self.asks:
                _, order_queue = self.asks[price]
                return order_queue[-1][1] + self.orders[order_queue[-1][0]].size
        else:
            if price in self.bids:
                _, order_queue = self.bids[price]
                return order_queue[-1][1] + self.orders[order_queue[-1][0]].size

        return 0

    def process_new_order(self, message: Message) -> "MarketOrderBook":
        new_order = OrderWithId(
            size=message.order.size,
            price=message.order.price,
            order_id=message.order_id,
        )
        new_orders = dict(self.orders)
        new_orders[message.order_id] = new_order

        if message.direction == MessageDirection.SELL:
            new_asks = self.asks.copy()
            if message.order.price in new_asks:
                total_quantity, order_queue = new_asks[message.order.price]
                new_asks[message.order.price] = (
                    total_quantity + message.order.size,
                    order_queue + ((message.order_id, total_quantity),),
                )
            else:
                new_asks[message.order.price] = (
                    message.order.size,
                    ((message.order_id, 0),),
                )
            return MarketOrderBook(orders=new_orders, bids=self.bids, asks=new_asks)
        else:
            new_bids = self.bids.copy()
            if message.order.price in new_bids:
                total_quantity, order_queue = new_bids[message.order.price]
                new_bids[message.order.price] = (
                    total_quantity + message.order.size,
                    order_queue + ((message.order_id, total_quantity),),
                )
            else:
                new_bids[message.order.price] = (
                    message.order.size,
                    ((message.order_id, 0),),
                )
            return MarketOrderBook(orders=new_orders, bids=new_bids, asks=self.asks)

    def process_delete_order(
        self, message: Message
    ) -> tuple["MarketOrderBook", QueuePositionDelta]:
        return self._reduce_liquidity(message)

    def process_cancel_order(
        self, message: Message
    ) -> tuple["MarketOrderBook", QueuePositionDelta]:
        return self._reduce_liquidity(message)

    def process_execute_order(
        self, message: Message
    ) -> tuple["MarketOrderBook", QueuePositionDelta]:
        return self._reduce_liquidity(message)

    def _get_target_order_details(
        self, message: Message
    ) -> tuple[OrderId | None, int, bool]:
        if message.order_id in self.orders:
            target_order = self.orders[message.order_id]
            is_full_remove = (message.event_type == EventType.DELETE) or (
                message.order.size >= target_order.size
            )
            return (
                message.order_id,
                min(message.order.size, target_order.size),
                is_full_remove,
            )

        anon_id = -message.order.price
        if anon_id in self.orders:
            target_order = self.orders[anon_id]
            is_full_remove = target_order.size <= message.order.size
            return anon_id, min(message.order.size, target_order.size), is_full_remove

        # If it's not in the book and not in the top 10 anonymous levels,
        # it was too deep to track. We ignore it.
        return None, 0, False

    def _reduce_liquidity(
        self, message: Message
    ) -> tuple["MarketOrderBook", QueuePositionDelta]:
        if message.event_type == EventType.EXECUTE_HIDDEN:
            target_order_id = None
        else:
            target_order_id, remove_qty, is_full_remove = (
                self._get_target_order_details(message)
            )

        if target_order_id is None:
            if message.event_type == EventType.EXECUTE_HIDDEN:
                visible_level = (
                    self.asks.get(message.order.price)
                    if message.direction == MessageDirection.SELL
                    else self.bids.get(message.order.price)
                )
                total_visible_size = visible_level[0] if visible_level else 0

                return self, QueuePositionDelta(
                    side=message.direction,
                    price=message.order.price,
                    delta=-message.order.size,
                    start_queue_position=total_visible_size,
                )
            else:
                return self, QueuePositionDelta(
                    side=message.direction,
                    price=message.order.price,
                    delta=0,
                    start_queue_position=-1,
                )

        new_orders = dict(self.orders)
        target_order = self.orders[target_order_id]

        if is_full_remove:
            del new_orders[target_order_id]
        else:
            new_orders[target_order_id] = OrderWithId(
                size=target_order.size - remove_qty,
                price=target_order.price,
                order_id=target_order.order_id,
            )

        if message.direction == MessageDirection.SELL:
            new_asks = self.asks.copy()
            old_level = new_asks[target_order.price]
            new_level, delta, start_pos = self._apply_queue_reduction(
                target_order_id, remove_qty, old_level, is_full_remove
            )

            if new_level[0] > 0:
                new_asks[target_order.price] = new_level
            else:
                del new_asks[target_order.price]

            return MarketOrderBook(
                orders=new_orders, bids=self.bids, asks=new_asks
            ), QueuePositionDelta(
                side=MessageDirection.SELL,
                price=target_order.price,
                delta=delta,
                start_queue_position=start_pos,
            )
        else:
            new_bids = self.bids.copy()
            old_level = new_bids[target_order.price]
            new_level, delta, start_pos = self._apply_queue_reduction(
                target_order_id, remove_qty, old_level, is_full_remove
            )

            if new_level[0] > 0:
                new_bids[target_order.price] = new_level
            else:
                del new_bids[target_order.price]

            return MarketOrderBook(
                orders=new_orders, bids=new_bids, asks=self.asks
            ), QueuePositionDelta(
                side=MessageDirection.BUY,
                price=target_order.price,
                delta=delta,
                start_queue_position=start_pos,
            )

    def _apply_queue_reduction(
        self, order_id: OrderId, quantity: int, old_level: Level, is_full_remove: bool
    ) -> tuple[Level, int, int]:
        new_order_queue = []
        delta = 0
        start_queue_position = 0

        for oid, pos in old_level[1]:
            if oid == order_id:
                start_queue_position = pos
                if not is_full_remove:
                    new_order_queue.append((oid, pos))
                delta = -quantity
            else:
                new_order_queue.append((oid, pos + delta))

        return (
            (old_level[0] - quantity, tuple(new_order_queue)),
            delta,
            start_queue_position,
        )
