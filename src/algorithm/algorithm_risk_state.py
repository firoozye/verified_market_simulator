from dataclasses import dataclass, replace
from typing import Self, override

from src.exceptions.invalidAlgoDecision import InvalidAlgoDecision
from src.models.models import EventType, MessageDirection, Order, PartialMessage
from src.models.order_book import OrderBook


@dataclass(slots=True, frozen=True)
class RiskLevels:
    capital: int
    lockedCapital: int = 0
    position: int = 0
    lockedPosition: int = 0

    @property
    def get_budget(self) -> int:
        return self.capital - self.lockedCapital

    @property
    def get_selling_power(self) -> int:
        return self.position - self.lockedPosition

    def check_risk_levels(self, message: PartialMessage) -> bool:
        if message.event_type != EventType.SUBMIT_ORDER:
            return True
        order = message.order
        if message.direction == MessageDirection.SELL:
            return self.get_selling_power >= order.size
        else:
            return self.get_budget >= order.price * order.size

    def update_risk_levels_for_submit_order(
        self, message: PartialMessage
    ) -> "RiskLevels":
        order = message.order
        if message.direction == MessageDirection.SELL:
            return replace(self, lockedPosition=self.lockedPosition + order.size)
        else:
            cost = order.size * order.price
            return replace(self, lockedCapital=self.lockedCapital + cost)

    def update_risk_levels_for_cancel(
        self, order: Order, direction: MessageDirection
    ) -> "RiskLevels":
        if direction == MessageDirection.SELL:
            return replace(self, lockedPosition=self.lockedPosition - order.size)
        else:
            cost = order.price * order.size
            return replace(self, lockedCapital=self.lockedCapital - cost)

    def update_risk_levels_for_fill(self, order: Order, direction: MessageDirection):
        cost = order.price * order.size
        if direction == MessageDirection.SELL:
            return replace(
                self,
                position=self.position - order.size,
                lockedPosition=self.lockedPosition - order.size,
                capital=self.capital + cost,
            )
        else:
            return replace(
                self,
                position=self.position + order.size,
                lockedCapital=self.lockedCapital - cost,
                capital=self.capital - cost,
            )


@dataclass(slots=True, frozen=True)
class AlgorithmRiskState(OrderBook[RiskLevels]):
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
        return self
        # because this is what we want to do, but there is delay so the
        # cancel might fail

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
