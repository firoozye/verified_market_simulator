from abc import ABC, abstractmethod
from datetime import datetime

from simulator.models import AlgorithmEvent, MarketState


class Algorithm(ABC):
    @abstractmethod
    def __init__(self):
        pass

    @abstractmethod
    def process(
        self, now: datetime, visible_market_state: MarketState
    ) -> list[AlgorithmEvent]:
        pass
