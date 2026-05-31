from datetime import datetime, timedelta
from pathlib import Path

from simulator.clock import Clock
from simulator.streamer import Streamer

s = Streamer(
    Path("data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv"),
    Path("data/AAPL_2026-01-02_34140000_57660000_message_10.csv"),
)

c = Clock(datetime.fromtimestamp(34140))

while True:
    snapshot = s.next_available_snapshot(c.now())
    # print(snapshot)
    c.advance(timedelta(seconds=1))
