from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.closed_trades import ClosedTrade


@dataclass(frozen=True, slots=True)
class HitRate:
    _wins: int = 0
    _count: int = 0

    def calculate(self, closedTrade: ClosedTrade) -> Self:
        return replace(
            self,
            _wins=self._wins + (1 if closedTrade.priceDelta > 0 else 0),
            _count=self._count + 1,
        )

    def get_value(self) -> float:
        return self._wins / self._count if self._count else 0.0
