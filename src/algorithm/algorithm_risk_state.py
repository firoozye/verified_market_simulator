from dataclasses import dataclass, replace
from datetime import datetime
from typing import Self, override

from src.exceptions.invalidAlgoDecision import InvalidAlgoDecision
from src.models import MessageDirection, OrderBook, PartialMessage

from .risk_stats import RiskStats


@dataclass(slots=True, frozen=True)
class AlgorithmRiskState(OrderBook[RiskStats]):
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

    def on_cancelled_order(self, cancelledOrderId: int) -> Self:
        maybeOrder = self.get_order_with_id(cancelledOrderId)
        if maybeOrder is None:
            return self
        order, direction = maybeOrder
        updatedStats = self.stats.update_risk_levels_for_cancel(order, direction)
        updatedState = super().cancel_type(order.order_id, direction)
        return replace(updatedState, stats=updatedStats)
