from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.closed_trade_metrics import ClosedTradeMetrics
from src.market.metrics.drawdown import Drawdown
from src.market.metrics.pnl import Pnl
from src.market.metrics.sharpe_ratio import Sharperatio
from src.models.models import OrderWithId


@dataclass(slots=True, frozen=True)
class AlgorithmPerformanceMetrics:
    _initial_budget: int
    _algo_bugdet: int
    # idk how to make this cleaner, cause both _algo_budget and the
    # _initial_budget need to be initialized to the same value
    _algo_position: int = 0
    _drawdown_metric: Drawdown = Drawdown()
    _pnl_metric: Pnl = Pnl()
    _sharpe_ratio_metric: Sharperatio = Sharperatio()
    _closed_trade_metrics: ClosedTradeMetrics = ClosedTradeMetrics()

    @property
    def pnl(self) -> int:
        return self._pnl_metric.get_value()

    @property
    def drawdown(self) -> float:
        return self._drawdown_metric.get_value()

    @property
    def sharpe_ratio(self) -> float:
        return self._sharpe_ratio_metric.get_value()

    @property
    def total_return_percentage(self) -> float:
        return self.pnl / self._initial_budget

    @property
    def hit_rate(self) -> float:
        return self._closed_trade_metrics.hit_rate

    @property
    def biggest_win(self) -> int:
        return self._closed_trade_metrics.biggest_win

    @property
    def biggest_loss(self) -> int:
        return self._closed_trade_metrics.biggest_loss

    @property
    def avg_gain(self) -> float:
        return self._closed_trade_metrics.avg_gain

    @property
    def avg_loss(self) -> float:
        return self._closed_trade_metrics.avg_loss

    def general_processing(self, filledOrder: OrderWithId) -> Self:
        equity: int = self._algo_bugdet + (self._algo_position * filledOrder.price)
        new_pnl = self._pnl_metric.calculate(equity, self._initial_budget)
        new_drawdown = self._drawdown_metric.calculate(filledOrder, equity)
        new_sharpe_ratio = self._sharpe_ratio_metric.calculate(equity)
        return replace(
            self,
            _pnl_metric=new_pnl,
            _drawdown_metric=new_drawdown,
            _sharpe_ratio_metric=new_sharpe_ratio,
        )

    def on_filled_ask(self, filledOrder: OrderWithId) -> Self:
        new_position = self._algo_position - filledOrder.size
        new_bugdet = self._algo_bugdet + (filledOrder.price * filledOrder.size)
        new_closed_metrics = self._closed_trade_metrics.on_filled_ask(filledOrder)
        new_state = replace(
            self,
            _algo_bugdet=new_bugdet,
            _algo_position=new_position,
            _closed_trade_metrics=new_closed_metrics,
        )
        return new_state.general_processing(filledOrder)

    def on_filled_bid(self, filledOrder: OrderWithId) -> Self:
        new_position = self._algo_position + filledOrder.size
        new_bugdet = self._algo_bugdet - (filledOrder.price * filledOrder.size)
        new_closed_metrics = self._closed_trade_metrics.on_filled_bid(filledOrder)
        new_state = replace(
            self,
            _algo_bugdet=new_bugdet,
            _algo_position=new_position,
            _closed_trade_metrics=new_closed_metrics,
        )
        return new_state.general_processing(filledOrder)
