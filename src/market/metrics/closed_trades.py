from dataclasses import dataclass, replace
from typing import Self

from src.models.models import MessageDirection, OrderWithId


@dataclass(frozen=True, slots=True)
class ClosedTrade:
    priceDelta: int
    size: int


@dataclass(frozen=True, slots=True)
class OpenTrade(OrderWithId):
    direction: MessageDirection


@dataclass(frozen=True, slots=True)
class ClosedTrades:
    openTrades: tuple[OpenTrade, ...] = ()

    @staticmethod
    def construct_closed_trade(
        closing: OpenTrade, opened: OpenTrade, shared_size: int
    ) -> ClosedTrade:
        # +1 when we close by selling a long, -1 when we close by buying back a short
        sign = 1 if closing.direction == MessageDirection.SELL else -1
        delta = sign * (closing.price - opened.price) * shared_size
        return ClosedTrade(priceDelta=delta, size=shared_size)

    def cross_with_open_trades(
        self, fill: OpenTrade
    ) -> tuple[Self, tuple[ClosedTrade, ...]]:
        if not self.openTrades or fill.direction == self.openTrades[0].direction:
            return replace(self, openTrades=self.openTrades + (fill,)), ()

        remaining = fill.size
        surviving: list[OpenTrade] = []
        new_closed: list[ClosedTrade] = []

        for opposite in self.openTrades:
            if remaining <= 0:
                surviving.append(opposite)
                continue
            shared = min(remaining, opposite.size)
            new_closed.append(self.construct_closed_trade(fill, opposite, shared))
            remaining -= shared
            leftover = opposite.size - shared
            if leftover > 0:
                surviving.append(replace(opposite, size=leftover))

        if remaining > 0:
            surviving.append(replace(fill, size=remaining))

        return replace(self, openTrades=tuple(surviving)), tuple(new_closed)

    def on_filled_ask(
        self, filledOrder: OrderWithId
    ) -> tuple[Self, tuple[ClosedTrade, ...]]:
        return self.cross_with_open_trades(
            OpenTrade(
                size=filledOrder.size,
                price=filledOrder.price,
                order_id=filledOrder.order_id,
                direction=MessageDirection.SELL,
            )
        )

    def on_filled_bid(
        self, filledOrder: OrderWithId
    ) -> tuple[Self, tuple[ClosedTrade, ...]]:
        return self.cross_with_open_trades(
            OpenTrade(
                size=filledOrder.size,
                price=filledOrder.price,
                order_id=filledOrder.order_id,
                direction=MessageDirection.BUY,
            )
        )
