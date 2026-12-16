from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.closed_trades import ClosedTrade


@dataclass(frozen=True, slots=True)
class AvgGain:
    _gross_profit: int = 0
    _wins: int = 0

    def calculate(self, closedTrade: ClosedTrade) -> Self:
        if closedTrade.priceDelta <= 0:
            return self
        return replace(
            self,
            _gross_profit=self._gross_profit + closedTrade.priceDelta,
            _wins=self._wins + 1,
        )

    def get_value(self) -> float:
        return self._gross_profit / self._wins if self._wins else 0.0
