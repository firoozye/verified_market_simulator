from datetime import datetime, timedelta
from pathlib import Path

from simulator.clock import Clock
from simulator.streamer import Streamer

c = Clock(datetime.fromtimestamp(34140))

try:
    with Streamer(
        Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
        Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
    ) as s:
        while True:
            snapshot = s.next_available_snapshot(c.now())
            c.advance(timedelta(seconds=1))
except Exception as e:
    print(e)
