from datetime import datetime
from pathlib import Path

from src.algorithm import STARTING_BUDGET, MeanReversionAlgorithm
from src.clock import Clock
from src.market import Market
from src.simulator import Simulator
from src.streamer import Streamer

with Streamer(
    Path("data/lobster_data/GM_2026-04-01_34140000_57660000_orderbook_10.csv"),
    Path("data/lobster_data/GM_2026-04-01_34140000_57660000_message_10.csv"),
) as streamer:
    clock = Clock(time=datetime.fromtimestamp(34140))
    market = Market()
    algo = MeanReversionAlgorithm(20)

    while market.is_running():
        snapshot = streamer.next_available_snapshot(clock.now())
        if snapshot is None:
            clock = Simulator.advance_clock(clock, market.tick_size())
            continue
        market = Simulator.process_snapshot(market, clock.now(), snapshot)
        market, filled_orders = Simulator.process_due_algorithm_events(
            market, clock.now()
        )
        visible_market_state = market.get_market_state(1)
        algo_event = algo.process(clock.now(), visible_market_state, filled_orders)
        market = Simulator.schedule_algorithm_event(market, algo_event, clock.now())
        clock = Simulator.advance_clock(clock, market.tick_size())
        print(
            market.get_market_state(1).pnl
            + algo.position_cnt
            * market.get_market_state(1).combined_snapshot.bids[0].price
            + algo.budget
            - STARTING_BUDGET * 10000
        )
