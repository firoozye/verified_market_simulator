from dataclasses import dataclass, replace
from typing import Self

from src.market.metrics.avg_gain import AvgGain
from src.market.metrics.avg_loss import AvgLoss
from src.market.metrics.biggest_loss import BiggestLoss
from src.market.metrics.biggest_win import BiggestWin
from src.market.metrics.closed_trades import ClosedTrade, ClosedTrades
from src.market.metrics.hit_rate import HitRate
from src.models.models import OrderWithId


@dataclass(frozen=True, slots=True)
class ClosedTradeMetrics:
    _closed_trades: ClosedTrades = ClosedTrades()
    _hit_rate: HitRate = HitRate()
    _biggest_win: BiggestWin = BiggestWin()
    _biggest_loss: BiggestLoss = BiggestLoss()
    _avg_gain: AvgGain = AvgGain()
    _avg_loss: AvgLoss = AvgLoss()

    @property
    def hit_rate(self) -> float:
        return self._hit_rate.get_value()

    @property
    def biggest_win(self) -> int:
        return self._biggest_win.get_value()

    @property
    def biggest_loss(self) -> int:
        return self._biggest_loss.get_value()

    @property
    def avg_gain(self) -> float:
        return self._avg_gain.get_value()

    @property
    def avg_loss(self) -> float:
        return self._avg_loss.get_value()

    def on_filled_ask(self, filledOrder: OrderWithId) -> Self:
        closed_trades, newly_closed = self._closed_trades.on_filled_ask(filledOrder)
        return self._absorb(closed_trades, newly_closed)

    def on_filled_bid(self, filledOrder: OrderWithId) -> Self:
        closed_trades, newly_closed = self._closed_trades.on_filled_bid(filledOrder)
        return self._absorb(closed_trades, newly_closed)

    def _absorb(
        self, closed_trades: ClosedTrades, newly_closed: tuple[ClosedTrade, ...]
    ) -> Self:
        hit_rate = self._hit_rate
        biggest_win = self._biggest_win
        biggest_loss = self._biggest_loss
        avg_gain = self._avg_gain
        avg_loss = self._avg_loss
        for trade in newly_closed:
            hit_rate = hit_rate.calculate(trade)
            biggest_win = biggest_win.calculate(trade)
            biggest_loss = biggest_loss.calculate(trade)
            avg_gain = avg_gain.calculate(trade)
            avg_loss = avg_loss.calculate(trade)
        return replace(
            self,
            _closed_trades=closed_trades,
            _hit_rate=hit_rate,
            _biggest_win=biggest_win,
            _biggest_loss=biggest_loss,
            _avg_gain=avg_gain,
            _avg_loss=avg_loss,
        )
