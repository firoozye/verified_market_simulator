from dataclasses import dataclass, replace
from typing import Self


@dataclass(frozen=True, slots=True)
class Pnl:
    pnl: int = 0

    def calculate(self, currentEquity: int, initialBudget: int) -> Self:
        return replace(self, pnl=currentEquity - initialBudget)

    def get_value(self) -> int:
        return self.pnl
