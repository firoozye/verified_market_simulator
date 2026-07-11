from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.closed_trades import ClosedTrade


@dataclass(frozen=True, slots=True)
class AvgLoss:
    _gross_loss: int = 0
    _losses: int = 0

    def calculate(self, closedTrade: ClosedTrade) -> Self:
        if closedTrade.priceDelta >= 0:
            return self
        return replace(
            self,
            _gross_loss=self._gross_loss + closedTrade.priceDelta,
            _losses=self._losses + 1,
        )

    def get_value(self) -> float:
        return self._gross_loss / self._losses if self._losses else 0.0
