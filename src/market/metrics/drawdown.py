from dataclasses import dataclass, replace
from typing import Self

from src.models.models import OrderWithId


@dataclass(frozen=True, slots=True)
class Drawdown:
    _max_equity: int = 0
    max_drawdown: float = 0.0

    def calculate(self, filledOrder: OrderWithId, currentEquity: int) -> Self:
        new_max_equity = max(self._max_equity, currentEquity)
        currentDrawdown: float = (new_max_equity - currentEquity) / new_max_equity
        new_max_drawdown = max(currentDrawdown, self.max_drawdown)
        return replace(self, _max_equity=new_max_equity, max_drawdown=new_max_drawdown)

    def get_value(self) -> float:
        return self.max_drawdown
