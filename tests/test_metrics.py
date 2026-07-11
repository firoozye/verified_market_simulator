import math
import pytest
from src.models.models import OrderWithId, MessageDirection
from src.market.metrics.drawdown import Drawdown
from src.market.metrics.sharpe_ratio import Sharperatio
from src.market.metrics.pnl import Pnl
from src.market.metrics.closed_trades import ClosedTrade, OpenTrade, ClosedTrades
from src.market.metrics.hit_rate import HitRate
from src.market.metrics.biggest_win import BiggestWin
from src.market.metrics.biggest_loss import BiggestLoss
from src.market.metrics.avg_gain import AvgGain
from src.market.metrics.avg_loss import AvgLoss
from src.market.metrics.closed_trade_metrics import ClosedTradeMetrics

def test_pnl():
    pnl = Pnl()
    assert pnl.get_value() == 0

    pnl2 = pnl.calculate(currentEquity=150, initialBudget=100)
    assert pnl2.get_value() == 50
    assert pnl.get_value() == 0  # ensure immutability

def test_drawdown():
    dd = Drawdown()
    assert dd.get_value() == 0.0

    dummy_order = OrderWithId(size=10, price=100, order_id=1)

    dd = dd.calculate(dummy_order, 100)  # max eq 100, dd = 0
    assert dd.get_value() == 0.0
    
    dd = dd.calculate(dummy_order, 90)   # max eq 100, eq 90, dd = 10/100 = 0.1
    assert math.isclose(dd.get_value(), 0.1)
    
    dd = dd.calculate(dummy_order, 110)  # max eq 110, eq 110, dd = 0, but max_dd remains 0.1
    assert math.isclose(dd.get_value(), 0.1)
    
    dd = dd.calculate(dummy_order, 55)   # max eq 110, eq 55, dd = 55/110 = 0.5
    assert math.isclose(dd.get_value(), 0.5)

def test_sharpe_ratio():
    sr = Sharperatio()
    assert sr.get_value() == 0.0

    sr = sr.calculate(100)
    assert sr.get_value() == 0.0

    sr = sr.calculate(110)
    assert sr.get_value() == 0.0

    sr = sr.calculate(105)
    assert sr.get_value() != 0.0

    with pytest.raises(ValueError):
        sr.calculate(0)

def test_hit_rate():
    hr = HitRate()
    assert hr.get_value() == 0.0

    hr = hr.calculate(ClosedTrade(priceDelta=10, size=1))
    assert hr.get_value() == 1.0

    hr = hr.calculate(ClosedTrade(priceDelta=-5, size=1))
    assert hr.get_value() == 0.5

    hr = hr.calculate(ClosedTrade(priceDelta=0, size=1))
    assert hr.get_value() == 1/3

def test_biggest_win_loss():
    bw = BiggestWin()
    bl = BiggestLoss()

    assert bw.get_value() == 0
    assert bl.get_value() == 0

    bw = bw.calculate(ClosedTrade(priceDelta=10, size=1))
    bl = bl.calculate(ClosedTrade(priceDelta=10, size=1))
    assert bw.get_value() == 10
    assert bl.get_value() == 0

    bw = bw.calculate(ClosedTrade(priceDelta=-5, size=1))
    bl = bl.calculate(ClosedTrade(priceDelta=-5, size=1))
    assert bw.get_value() == 10
    assert bl.get_value() == -5

    bw = bw.calculate(ClosedTrade(priceDelta=20, size=1))
    bl = bl.calculate(ClosedTrade(priceDelta=-10, size=1))
    assert bw.get_value() == 20
    assert bl.get_value() == -10

def test_avg_gain_loss():
    ag = AvgGain()
    al = AvgLoss()

    assert ag.get_value() == 0.0
    assert al.get_value() == 0.0

    t1 = ClosedTrade(priceDelta=10, size=1)
    t2 = ClosedTrade(priceDelta=20, size=1)
    t3 = ClosedTrade(priceDelta=-10, size=1)
    t4 = ClosedTrade(priceDelta=-5, size=1)
    
    ag = ag.calculate(t1)
    al = al.calculate(t1)
    assert ag.get_value() == 10.0
    assert al.get_value() == 0.0

    ag = ag.calculate(t2)
    al = al.calculate(t2)
    assert ag.get_value() == 15.0
    
    ag = ag.calculate(t3)
    al = al.calculate(t3)
    assert ag.get_value() == 15.0
    assert al.get_value() == -10.0

    ag = ag.calculate(t4)
    al = al.calculate(t4)
    assert ag.get_value() == 15.0
    assert al.get_value() == -7.5

def test_closed_trades():
    ct = ClosedTrades()
    assert len(ct.openTrades) == 0

    order_ask = OrderWithId(size=10, price=100, order_id=1)
    ct, newly_closed = ct.on_filled_ask(order_ask)
    assert len(newly_closed) == 0
    assert len(ct.openTrades) == 1
    assert ct.openTrades[0].direction == MessageDirection.SELL
    assert ct.openTrades[0].size == 10
    assert ct.openTrades[0].price == 100

    order_bid = OrderWithId(size=5, price=90, order_id=2)
    ct, newly_closed = ct.on_filled_bid(order_bid)
    assert len(newly_closed) == 1
    assert newly_closed[0].priceDelta == 50
    assert newly_closed[0].size == 5
    assert len(ct.openTrades) == 1
    assert ct.openTrades[0].size == 5

    order_bid2 = OrderWithId(size=10, price=110, order_id=3)
    ct, newly_closed = ct.on_filled_bid(order_bid2)
    assert len(newly_closed) == 1
    assert newly_closed[0].priceDelta == -50
    assert newly_closed[0].size == 5
    assert len(ct.openTrades) == 1
    assert ct.openTrades[0].direction == MessageDirection.BUY
    assert ct.openTrades[0].size == 5

    order_ask2 = OrderWithId(size=2, price=120, order_id=4)
    ct, newly_closed = ct.on_filled_ask(order_ask2)
    assert len(newly_closed) == 1
    assert newly_closed[0].priceDelta == 20
    assert newly_closed[0].size == 2
    assert len(ct.openTrades) == 1
    assert ct.openTrades[0].direction == MessageDirection.BUY
    assert ct.openTrades[0].size == 3

def test_closed_trade_metrics():
    ctm = ClosedTradeMetrics()

    assert ctm.hit_rate == 0.0
    assert ctm.biggest_win == 0
    assert ctm.biggest_loss == 0
    assert ctm.avg_gain == 0.0
    assert ctm.avg_loss == 0.0

    ctm = ctm.on_filled_ask(OrderWithId(size=10, price=100, order_id=1))
    
    ctm = ctm.on_filled_bid(OrderWithId(size=5, price=90, order_id=2))
    assert math.isclose(ctm.hit_rate, 1.0)
    assert ctm.biggest_win == 50
    assert ctm.biggest_loss == 0
    assert math.isclose(ctm.avg_gain, 50.0)
    assert math.isclose(ctm.avg_loss, 0.0)

    ctm = ctm.on_filled_bid(OrderWithId(size=10, price=110, order_id=3))
    assert math.isclose(ctm.hit_rate, 0.5)
    assert ctm.biggest_win == 50
    assert ctm.biggest_loss == -50
    assert math.isclose(ctm.avg_gain, 50.0)
    assert math.isclose(ctm.avg_loss, -50.0)

    ctm = ctm.on_filled_ask(OrderWithId(size=5, price=120, order_id=4))
    assert math.isclose(ctm.hit_rate, 2/3)
    assert ctm.biggest_win == 50
    assert ctm.biggest_loss == -50
    assert math.isclose(ctm.avg_gain, 50.0)
    assert math.isclose(ctm.avg_loss, -50.0)
