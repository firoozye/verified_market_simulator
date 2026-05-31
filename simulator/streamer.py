from datetime import datetime
from pathlib import Path

from simulator.models import Snapshot

class Streamer:
    def __init__(self, orderbook_path: Path, messages_path: Path):
        pass

    def next_available(self, now: datetime) -> Snapshot | None:
        pass
