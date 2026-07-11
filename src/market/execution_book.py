from dataclasses import dataclass, field, replace

from src.market.algo_order_book import AlgoOrderBook
from src.market.market_order_book import MarketOrderBook
from src.models.models import (
    EventType,
    ExecutedOrderReport,
    HistoricalOrderExecution,
    Message,
    MessageDirection,
    Order,
    OrderState,
    Snapshot,
    VisibleMarketState,
)


@dataclass(slots=True, frozen=True)
class ExecutionBook:
    algo_order_book: AlgoOrderBook = field(default_factory=AlgoOrderBook)
    market_order_book: MarketOrderBook = field(default_factory=MarketOrderBook)
    consumed_order_volume: dict[int, int] = field(
        default_factory=dict
    )  # We do not clear dead orders which is fine but it might be a good idea to clear
    # them out at some point to save memory.

    def initialize_from_snapshot(self, snapshot: Snapshot) -> "ExecutionBook":
        from datetime import datetime

        market_book = self.market_order_book

        # Inject Anonymous asks
        for ask in snapshot.asks:
            if (
                ask.price == 9999999999
            ):  # Skip the placeholder ask with price 9999999999
                continue
            msg = Message(
                time=datetime.fromtimestamp(0),
                event_type=EventType.SUBMIT_ORDER,
                order_id=-ask.price,
                order=ask,
                direction=MessageDirection.SELL,
            )
            market_book = market_book.process_new_order(msg)

        # Inject Anonymous bids
        for bid in snapshot.bids:
            if (
                bid.price == -9999999999
            ):  # Skip the placeholder bid with price -9999999999
                continue
            msg = Message(
                time=datetime.fromtimestamp(0),
                event_type=EventType.SUBMIT_ORDER,
                order_id=-bid.price,
                order=bid,
                direction=MessageDirection.BUY,
            )
            market_book = market_book.process_new_order(msg)

        return ExecutionBook(
            algo_order_book=self.algo_order_book,
            market_order_book=market_book,
            consumed_order_volume=self.consumed_order_volume,
        )

    def process_new_market_message(
        self, message: Message
    ) -> tuple["ExecutionBook", tuple[ExecutedOrderReport, ...]]:
        match message.event_type:
            case EventType.SUBMIT_ORDER:
                new_market_order_book = self.market_order_book.process_new_order(
                    message
                )
                return ExecutionBook(
                    algo_order_book=self.algo_order_book,
                    market_order_book=new_market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple()
            case EventType.CANCEL:
                new_market_order_book, queue_position_delta = (
                    self.market_order_book.process_cancel_order(message)
                )
                new_algo_order_book = self.algo_order_book.apply_queue_position_delta(
                    queue_position_delta
                )
                return ExecutionBook(
                    algo_order_book=new_algo_order_book,
                    market_order_book=new_market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple()
            case EventType.DELETE:
                new_market_order_book, queue_position_delta = (
                    self.market_order_book.process_delete_order(message)
                )
                new_algo_order_book = self.algo_order_book.apply_queue_position_delta(
                    queue_position_delta
                )
                return ExecutionBook(
                    algo_order_book=new_algo_order_book,
                    market_order_book=new_market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple()
            case EventType.EXECUTE_VISIBLE:
                new_market_order_book, queue_position_delta = (
                    self.market_order_book.process_execute_order(message)
                )

                # Check for passive fills of algo orders at this exact price/queue
                if queue_position_delta.start_queue_position == -1:
                    executed_size = 0
                else:
                    executed_size = message.order.size

                historical_exec = HistoricalOrderExecution(
                    direction=message.direction,
                    price=message.order.price,
                    executed_size=executed_size,
                    queue_position=max(0, queue_position_delta.start_queue_position),
                )
                new_algo_order_book, fills = (
                    self.algo_order_book.match_with_market_execution(historical_exec)
                )

                # Advance queue positions for remaining algo orders at this level.
                new_algo_order_book = new_algo_order_book.apply_queue_position_delta(
                    queue_position_delta
                )

                return ExecutionBook(
                    algo_order_book=new_algo_order_book,
                    market_order_book=new_market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple(fills)
            case EventType.EXECUTE_HIDDEN:
                return (
                    self,
                    tuple(),
                )  # For hidden executions, we do not update the order book state since
            # the orders are hidden and not visible to the algorithm.
            # However, we may want to log or track these events for analysis.
            case EventType.CROSS_TRADE:
                return (
                    self,
                    tuple(),
                )  # For cross trades, we do not update the order book state since these
            # trades occur off-exchange and do not affect the visible order book
            case EventType.TRADING_HALT:
                return (
                    self,
                    tuple(),
                )  # For trading halts, we do not update the order book state since
            # trading is paused and no new orders can be submitted or executed
            case _:
                raise ValueError(f"Unsupported event type: {message.event_type}")

    def process_new_algo_message(
        self, message: Message
    ) -> tuple["ExecutionBook", tuple[ExecutedOrderReport, ...]]:
        match message.event_type:
            case EventType.SUBMIT_ORDER:
                return self.process_new_algo_submit_order(message)
            case EventType.CANCEL:
                new_algo_order_book = self.algo_order_book.cancel_order(message)
                return ExecutionBook(
                    algo_order_book=new_algo_order_book,
                    market_order_book=self.market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple()
            case EventType.DELETE:
                new_algo_order_book = self.algo_order_book.delete_order(message)
                return ExecutionBook(
                    algo_order_book=new_algo_order_book,
                    market_order_book=self.market_order_book,
                    consumed_order_volume=self.consumed_order_volume,
                ), tuple()
            case _:
                raise ValueError(f"Unsupported event type: {message.event_type}")

    def process_new_algo_submit_order(
        self, message: Message
    ) -> tuple["ExecutionBook", tuple[ExecutedOrderReport, ...]]:
        fills = []
        remaining_size = message.order.size
        new_consumed_volume = dict(self.consumed_order_volume)
        total_filled_so_far = 0

        # 1. Aggressive Matching against historical book (Ghost execution)
        if message.direction == MessageDirection.BUY:
            # Match against historical asks (which are lowest to highest)
            for price in self.market_order_book.asks.keys():
                if message.order.price < price or remaining_size == 0:
                    break

                _, order_queue = self.market_order_book.asks[price]
                for order_id, _ in order_queue:
                    if remaining_size == 0:
                        break

                    real_order = self.market_order_book.orders.get(order_id)
                    if not real_order:
                        continue

                    consumed_qty = new_consumed_volume.get(order_id, 0)
                    available_qty = max(0, real_order.size - consumed_qty)

                    fill_qty = min(remaining_size, available_qty)
                    if fill_qty > 0:
                        total_filled_so_far += fill_qty
                        remaining_size -= fill_qty
                        new_consumed_volume[order_id] = consumed_qty + fill_qty

                        is_filled = total_filled_so_far == message.order.size
                        fills.append(
                            ExecutedOrderReport(
                                order_id=message.order_id,
                                filled_size=fill_qty,
                                cummulated_filled_size=total_filled_so_far,
                                order_state=OrderState.FILLED
                                if is_filled
                                else OrderState.PARTIALLY_FILLED,
                            )
                        )
        else:
            # Match against historical bids (which we want highest to lowest)
            for price in reversed(self.market_order_book.bids.keys()):
                if message.order.price > price or remaining_size == 0:
                    break

                _, order_queue = self.market_order_book.bids[price]
                for order_id, _ in order_queue:
                    if remaining_size == 0:
                        break

                    real_order = self.market_order_book.orders.get(order_id)
                    if not real_order:
                        continue

                    consumed_qty = new_consumed_volume.get(order_id, 0)
                    available_qty = max(0, real_order.size - consumed_qty)

                    fill_qty = min(remaining_size, available_qty)
                    if fill_qty > 0:
                        total_filled_so_far += fill_qty
                        remaining_size -= fill_qty
                        new_consumed_volume[order_id] = consumed_qty + fill_qty

                        is_filled = total_filled_so_far == message.order.size
                        fills.append(
                            ExecutedOrderReport(
                                order_id=message.order_id,
                                filled_size=fill_qty,
                                cummulated_filled_size=total_filled_so_far,
                                order_state=OrderState.FILLED
                                if is_filled
                                else OrderState.PARTIALLY_FILLED,
                            )
                        )

        # 2. Leftover becomes passive volume in AlgoOrderBook
        new_algo_book = self.algo_order_book
        if remaining_size > 0:
            remainder_order = replace(message.order, size=remaining_size)
            remainder_msg = replace(message, order=remainder_order)
            queue_position = self.market_order_book.get_next_queue_position(
                remainder_msg.order.price, remainder_msg.direction
            )
            new_algo_book = new_algo_book.add_new_message(remainder_msg, queue_position)

        return ExecutionBook(
            algo_order_book=new_algo_book,
            market_order_book=self.market_order_book,
            consumed_order_volume=new_consumed_volume,
        ), tuple(fills)

    def combine_with_snapshot(self, snapshot: Snapshot) -> Snapshot:
        algo_snapshot = self.algo_order_book.get_immutable_snapshot()

        # Combine asks
        combined_asks = {}
        for order in list(algo_snapshot.asks) + list(snapshot.asks):
            if order.price in combined_asks:
                combined_asks[order.price] += order.size
            else:
                combined_asks[order.price] = order.size

        # Combine bids
        combined_bids = {}
        for order in list(algo_snapshot.bids) + list(snapshot.bids):
            if order.price in combined_bids:
                combined_bids[order.price] += order.size
            else:
                combined_bids[order.price] = order.size

        new_asks = [Order(size, price) for price, size in sorted(combined_asks.items())]
        new_bids = [
            Order(size, price)
            for price, size in sorted(combined_bids.items(), reverse=True)
        ]

        return Snapshot(asks=tuple(new_asks), bids=tuple(new_bids))

    def get_visible_state(self, depth: int) -> VisibleMarketState:
        algo_snapshot = self.algo_order_book.get_immutable_snapshot()

        # Reconstruct market snapshot
        asks = []
        for price, level in self.market_order_book.asks.items():
            asks.append(Order(level[0], price))

        bids = []
        for price, level in reversed(self.market_order_book.bids.items()):
            bids.append(Order(level[0], price))

        market_snapshot = Snapshot(tuple(asks), tuple(bids))
        combined_snapshot = self.combine_with_snapshot(market_snapshot)

        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_order_snapshot=algo_snapshot.get_certain_depth(depth),
            pnl=self.algo_order_book.pnl,
        )

    def get_market_order_book_snapshot(self) -> Snapshot:
        return self.market_order_book.to_snapshot()

    def get_market_state(self, depth: int) -> VisibleMarketState:
        algo_snapshot = self.algo_order_book.get_immutable_snapshot()

        # Reconstruct market snapshot
        asks = []
        for price in self.market_order_book.asks.keys():
            asks.append(Order(self.market_order_book.asks[price][0], price))

        bids = []
        for price in reversed(self.market_order_book.bids.keys()):
            bids.append(Order(self.market_order_book.bids[price][0], price))

        market_snapshot = Snapshot(tuple(asks), tuple(bids))

        # Combine algo snapshot with market snapshot to get combined view
        combined_asks = {}
        for order in list(algo_snapshot.asks) + list(market_snapshot.asks):
            if order.price in combined_asks:
                combined_asks[order.price] += order.size
            else:
                combined_asks[order.price] = order.size

        combined_bids = {}
        for order in list(algo_snapshot.bids) + list(market_snapshot.bids):
            if order.price in combined_bids:
                combined_bids[order.price] += order.size
            else:
                combined_bids[order.price] = order.size

        new_asks = [Order(size, price) for price, size in sorted(combined_asks.items())]
        new_bids = [
            Order(size, price)
            for price, size in sorted(combined_bids.items(), reverse=True)
        ]

        combined_snapshot = Snapshot(asks=tuple(new_asks), bids=tuple(new_bids))

        return VisibleMarketState(
            combined_snapshot=combined_snapshot.get_certain_depth(depth),
            algo_order_snapshot=algo_snapshot.get_certain_depth(depth),
            pnl=self.algo_order_book.pnl,
        )
