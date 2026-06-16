from dataclasses import dataclass, replace
from typing import Self, override

from src.algorithm.risk_stats import RiskStats
from src.exceptions.invalidAlgoDecision import InvalidAlgoDecision
from src.models.models import MessageDirection, PartialMessage
from src.models.order_book import OrderBook


@dataclass(slots=True, frozen=True)
class AlgorithmRiskState(OrderBook[RiskStats]):
    def check_risk(self, message: PartialMessage) -> bool:
        return self.stats.check_risk_levels(message)

    @override
    def submit_order_type(self, message: PartialMessage) -> Self:
        if not self.check_risk(message):
            raise InvalidAlgoDecision(
                "Users order exceeded the availabel budget or risk levels"
            )
        updatedStats = self.stats.update_risk_levels_for_submit_order(message)
        updatedState = super().submit_order_type(message)
        return replace(updatedState, stats=updatedStats)

    @override
    def cancel_type(self, order_id: int, direction: MessageDirection) -> Self:
        # Intentionally a no-op: risk/order-book is updated only after the exchange confirms
        # cancellation via `on_cancelled_order`.
        return self

    def on_filled_order(self, filledOrderId: int) -> Self:
        maybeOrder = self.get_order_with_id(filledOrderId)
        if maybeOrder is None:
            raise ValueError(
                "Something is quite bad cause order that is not in the algo state was filled"
            )
        order, direction = maybeOrder
        updatedStats = self.stats.update_risk_levels_for_fill(order, direction)
        updatedState = super().cancel_type(order.order_id, direction)
        # cancel, because technically filling smth is also just getting rid of it from our book
        return replace(updatedState, stats=updatedStats)

    def on_cancelled_order(self, cancelledOrderId: int) -> Self:
        maybeOrder = self.get_order_with_id(cancelledOrderId)
        if maybeOrder is None:
            return self
        order, direction = maybeOrder
        updatedStats = self.stats.update_risk_levels_for_cancel(order, direction)
        updatedState = super().cancel_type(order.order_id, direction)
        return replace(updatedState, stats=updatedStats)
