from dataclasses import dataclass, replace
from math import sqrt
from typing import Self


@dataclass(frozen=True, slots=True)
class Sharperatio:
    _count: int = 0
    _previous_equity: int = 0
    _miu: float = 0.0
    _mse: float = 0.0
    sharpe_ratio: float = 0.0

    def calculate(self, current_equity: float) -> Self:
        if current_equity <= 0:
            raise ValueError("Equity of the algo must be bigger than zero")

        if self._previous_equity == 0:
            # first iteration cant do anything
            return replace(self, _previous_equity=current_equity)

        current_return = (
            current_equity - self._previous_equity
        ) / self._previous_equity

        new_count = self._count + 1

        # Welford's algorithm for anyone interested
        delta = current_return - self._miu
        new_miu = self._miu + delta / new_count
        delta2 = current_return - new_miu
        new_mse = self._mse + delta * delta2

        if new_count < 2:
            return replace(
                self,
                _count=new_count,
                _previous_equity=current_equity,
                _miu=new_miu,
                _mse=new_mse,
                sharpe_ratio=0.0,
            )

        variance = new_mse / (new_count - 1)
        standard_deviation = sqrt(variance)

        if standard_deviation == 0.0:
            new_sharpe_ratio_annualized = 0.0
        else:
            new_sharpe = new_miu / standard_deviation
            new_sharpe_ratio_annualized = new_sharpe * sqrt(252)

        return replace(
            self,
            _count=new_count,
            _previous_equity=current_equity,
            _miu=new_miu,
            _mse=new_mse,
            sharpe_ratio=new_sharpe_ratio_annualized,
        )

    def get_value(self) -> float:
        return self.sharpe_ratio
