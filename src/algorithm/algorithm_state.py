from dataclasses import dataclass, replace
from typing import override

from src.exceptions.invalidAlgoDecision import InvalidAlgoDecision
from src.models.models import EventType, MessageDirection, PartialMessage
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

    def update_risk_levels(
        self, message: PartialMessage, orderBook: OrderBook
    ) -> "RiskLevels":
        if self.check_risk_levels(message):
            raise InvalidAlgoDecision(
                "Submited Order is outside algorithm set risk levels"
            )
        if message.event_type == EventType.SUBMIT_ORDER:
            return self.__update_risk_levels_for_submit_order(message)
        else:
            return self.__update_risk_levels_for_cancel(message, orderBook)

    def __update_risk_levels_for_submit_order(
        self, message: PartialMessage
    ) -> "RiskLevels":
        order = message.order
        if message.direction == MessageDirection.SELL:
            return replace(self, lockedPosition=self.lockedPosition + order.size)
        else:
            cost = order.size * order.price
            return replace(self, lockedCapital=self.lockedCapital + cost)

    def __update_risk_levels_for_cancel(
        self, message: PartialMessage, orderBook: OrderBook
    ) -> "RiskLevels":
        cancelled_order = orderBook.get_order_with_id(message.order_id)
        if cancelled_order is None:
            return self
        if message.direction == MessageDirection.SELL:
            return replace(
                self, lockedPosition=self.lockedPosition - cancelled_order.size
            )
        else:
            cost = cancelled_order.price * cancelled_order.size
            return replace(self, lockedCapital=self.lockedCapital - cost)


@dataclass(slots=True, frozen=True)
class AlgorithmState(OrderBook[RiskLevels]):
    def check_risk(self, message: PartialMessage) -> bool:
        return self.stats.check_risk_levels(message)

    @override
    def add_new_message(self, message: PartialMessage) -> OrderBook:
        updated_stats = self.stats.update_risk_levels(message, self)
        updated_state = super().add_new_message(message)
        return replace(updated_state, stats=updated_stats)
