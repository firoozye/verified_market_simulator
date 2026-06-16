from datetime import datetime
from pathlib import Path

from src.algorithm.algorithm_risk_state import AlgorithmRiskState
from src.algorithm.mean_reversion_strategy import (
    MeanReversionState,
    MeanReversionStrategy,
)
from src.algorithm.risk_stats import RiskStats
from src.clock import Clock
from src.market.market import Market
from src.simulator import Simulator
from src.streamer import Streamer

# try:
with Streamer(
    Path("data/AAPL_2026-01-09_34140000_57660000_orderbook_10.csv"),
    Path("data/AAPL_2026-01-09_34140000_57660000_message_10.csv"),
) as streamer:
    clock = Clock(time=datetime.fromtimestamp(34140))
    market = Market()
    algo = MeanReversionStrategy()
    userState = MeanReversionState()
    initial_budget: int = 100000 * 10000
    algoRiskState = AlgorithmRiskState(RiskStats(initial_budget))

    while market.is_running():
        snapshot = streamer.next_available_snapshot(clock.now())
        if snapshot is None:
            clock = Simulator.advance_clock(clock, market.tick_size())
            continue
        market = Simulator.process_snapshot(market, clock.now(), snapshot)
        market, filledOrders, cancelledOrders = Simulator.process_due_algorithm_events(
            market, clock.now()
        )
        visible_market_state = market.get_market_state(1)
        userState, algoRiskState = algo.internal_on_filled_orders(
            userState, filledOrders, algoRiskState
        )
        userState, algoRiskState = algo.internal_on_cancelled_order(
            userState, cancelledOrders, algoRiskState
        )
        algo_orders, userState, algoRiskState = algo.internal_process(
            userState, visible_market_state, algoRiskState
        )
        # print(len(algo_orders))
        market = Simulator.schedule_algorithm_event(market, algo_orders, clock.now())
        clock = Simulator.advance_clock(clock, market.tick_size())

        print(
            algoRiskState.stats.capital
            + algoRiskState.stats.position
            * visible_market_state.combined_snapshot.bids[0].price
            - initial_budget
        )

# except Exception as e:
#     print(e)
