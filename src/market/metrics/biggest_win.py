from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.closed_trades import ClosedTrade


@dataclass(frozen=True, slots=True)
class BiggestWin:
    _max_win: int = 0

    def calculate(self, closedTrade: ClosedTrade) -> Self:
        return replace(self, _max_win=max(self._max_win, closedTrade.priceDelta))

    def get_value(self) -> int:
        return self._max_win
