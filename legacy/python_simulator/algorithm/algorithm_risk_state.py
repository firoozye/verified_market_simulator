from dataclasses import dataclass, replace
from datetime import datetime
from typing import Self, override

from src.exceptions.invalidAlgoDecision import InvalidAlgoDecision
from src.market.algo_metrics import AlgorithmPerformanceMetrics
from src.models import MessageDirection, OrderBook, PartialMessage
from src.models.models import OrderState, OrderWithId

from .risk_stats import RiskStats


@dataclass(slots=True, frozen=True)
class AlgorithmRiskState(OrderBook[RiskStats]):
    metrics: AlgorithmPerformanceMetrics | None = None

    def check_risk(self, message: PartialMessage, time: datetime) -> bool:
        return self.stats.check_risk_levels(message, time)

    @override
    def submit_order_type(self, message: PartialMessage, time: datetime) -> Self:
        if not self.check_risk(message, time):
            raise InvalidAlgoDecision("Order exceeds available budget or risk limits")
        updatedStats = self.stats.update_risk_levels_for_submit_order(message)
        updatedState = super().submit_order_type(message, time)
        return replace(updatedState, stats=updatedStats)

    @override
    def cancel_type(self, order_id: int, direction: MessageDirection) -> Self:
        # Intentionally a no-op: risk/order-book is updated only after the exchange
        # confirms
        # cancellation via `on_cancelled_order`.
        return self

    def on_filled_order(self, filledOrderId: int) -> Self:
        maybeOrder = self.get_order_with_id(filledOrderId)
        if maybeOrder is None:
            raise ValueError(
                f"Filled order_id={filledOrderId} was not found in AlgorithmRiskState"
            )
        order, direction = maybeOrder
        updatedStats = self.stats.update_risk_levels_for_fill(order, direction)
        updatedState = super().cancel_type(order.order_id, direction)
        # cancel, because technically filling smth is also just getting rid of it from
        # our book
        return replace(updatedState, stats=updatedStats)

    def on_partial_filled_order(self, partiallyFilledOrderId: int) -> Self:
        # Kept for backward compatibility with existing call sites.
        # Use `on_fill_report` for quantity-aware partial fill updates.
        return self

    def on_fill_report(
        self,
        order_id: int,
        filled_size: int,
        order_state: OrderState,
    ) -> Self:
        maybeOrder = self.get_order_with_id(order_id)
        if maybeOrder is None or filled_size <= 0:
            return self

        order, direction = maybeOrder
        applied_fill = min(filled_size, order.size)
        if applied_fill <= 0:
            return self

        new_metrics = self.metrics
        if new_metrics is not None:
            if direction == MessageDirection.SELL:
                new_metrics = new_metrics.on_filled_ask(order.price, applied_fill)
            else:
                new_metrics = new_metrics.on_filled_bid(order.price, applied_fill)

        fill_order = OrderWithId(
            size=applied_fill,
            price=order.price,
            order_id=order.order_id,
        )
        updated_stats = self.stats.update_risk_levels_for_fill(fill_order, direction)
        remaining_size = order.size - applied_fill

        if order_state == OrderState.FILLED or remaining_size <= 0:
            updated_state = super().cancel_type(order.order_id, direction)
            return replace(updated_state, stats=updated_stats, metrics=new_metrics)

        if direction == MessageDirection.SELL:
            new_asks = tuple(
                OrderWithId(
                    size=remaining_size if o.order_id == order_id else o.size,
                    price=o.price,
                    order_id=o.order_id,
                )
                for o in self.asks
            )
            return replace(
                self, asks=new_asks, stats=updated_stats, metrics=new_metrics
            )

        new_bids = tuple(
            OrderWithId(
                size=remaining_size if o.order_id == order_id else o.size,
                price=o.price,
                order_id=o.order_id,
            )
            for o in self.bids
        )
        return replace(self, bids=new_bids, stats=updated_stats, metrics=new_metrics)

    def on_cancelled_order(self, cancelledOrderId: int) -> Self:
        maybeOrder = self.get_order_with_id(cancelledOrderId)
        if maybeOrder is None:
            return self
        order, direction = maybeOrder
        updatedStats = self.stats.update_risk_levels_for_cancel(order, direction)
        updatedState = super().cancel_type(order.order_id, direction)
        return replace(updatedState, stats=updatedStats)
