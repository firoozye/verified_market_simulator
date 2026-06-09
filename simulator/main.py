from datetime import datetime
from pathlib import Path

from simulator.clock import Clock
from simulator.market import Market
from simulator.streamer import Streamer

c = Clock(datetime.fromtimestamp(34140))

try:
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as s:
        market = Market()
        while market.is_running():
            snapshot = s.next_available_snapshot(c.now())
            if snapshot is None:
                c.advance(market.tick_size())
                continue
            market.process_snapshot(c.now(), snapshot)
            market.process_due_algorithm_events(c.now())
            visible_market_state = market.get_market_state(1)
            # algo things

            c.advance(market.tick_size())
except Exception as e:
    print(e)
