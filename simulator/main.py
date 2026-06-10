from datetime import datetime
from pathlib import Path

from simulator.algorithm import MeanReversionAlgorithm, STARTING_BUDGET
from simulator.clock import Clock
from simulator.market import Market
from simulator.streamer import Streamer

try:
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as streamer:
        clock = Clock(datetime.fromtimestamp(34140))
        market = Market()
        algo = MeanReversionAlgorithm(20)

        while market.is_running():
            snapshot = streamer.next_available_snapshot(clock.now())
            if snapshot is None:
                clock.advance(market.tick_size())
                continue
            market.process_snapshot(clock.now(), snapshot)
            filled_orders = market.process_due_algorithm_events(clock.now())
            visible_market_state = market.get_market_state(1)
            algo_event = algo.process(clock.now(), visible_market_state, filled_orders)
            market.schedule_algorithm_event(algo_event, clock.now())
            clock.advance(market.tick_size())
            print(
                market.get_market_state(1).pnl
                + algo.position_cnt
                * market.get_market_state(1).combined_snapshot.bids[0].price
                + algo.budget
                - STARTING_BUDGET * 10000
            )
except Exception as e:
    print(e)
