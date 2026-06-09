from datetime import datetime
from pathlib import Path

from simulator.algorithm import MeanReversionAlgorithm
from simulator.clock import Clock
from simulator.market import Market
from simulator.streamer import Streamer

try:
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as s:
        c = Clock(datetime.fromtimestamp(34140))
        market = Market()
        algo = MeanReversionAlgorithm(20)

        while market.is_running():
            snapshot = s.next_available_snapshot(c.now())
            if snapshot is None:
                c.advance(market.tick_size())
                continue
            market.process_snapshot(c.now(), snapshot)
            filled_orders = market.process_due_algorithm_events(c.now())
            visible_market_state = market.get_market_state(1)
            algo_event = algo.process(c.now(), visible_market_state, filled_orders)
            market.schedule_algorithm_event(algo_event, c.now())
            c.advance(market.tick_size())
            print(
                market.get_market_state(1).pnl
                + algo.position_cnt
                * market.get_market_state(1).combined_snapshot.bids[0].price
                + algo.budget
            )
except Exception as e:
    print(e)
