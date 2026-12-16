from dataclasses import dataclass, replace
from datetime import datetime

from src.helpers import is_regular_trading_hours
from src.models import EventType, MessageDirection, Order, PartialMessage


@dataclass(slots=True, frozen=True)
class RiskStats:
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

    def check_risk_levels(self, message: PartialMessage, time: datetime) -> bool:
        if not is_regular_trading_hours(time):
            return False
        if message.event_type != EventType.SUBMIT_ORDER:
            return True
        order = message.order
        if message.direction == MessageDirection.SELL:
            return self.get_selling_power >= order.size
        else:
            return self.get_budget >= order.price * order.size

    def update_risk_levels_for_submit_order(
        self, message: PartialMessage
    ) -> "RiskStats":
        order = message.order
        if message.direction == MessageDirection.SELL:
            return replace(self, lockedPosition=self.lockedPosition + order.size)
        else:
            cost = order.size * order.price
            return replace(self, lockedCapital=self.lockedCapital + cost)

    def update_risk_levels_for_cancel(
        self, order: Order, direction: MessageDirection
    ) -> "RiskStats":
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
