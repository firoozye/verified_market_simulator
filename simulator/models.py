from dataclasses import dataclass
from datetime import datetime

class Snapshot:
    pass

class MarketState:
    pass

class AlgorithmEvent:
    pass

@dataclass(slots=True, frozen=True)
class TimedAlgorithmEvent:
    time: datetime
    event: AlgorithmEvent
