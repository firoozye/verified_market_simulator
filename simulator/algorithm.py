from abc import ABC, abstractmethod
from datetime import datetime

from simulator.models import AlgorithmEvent, MarketState, MessageDirection, AlgoOrder


class Algorithm(ABC):
    @abstractmethod
    def __init__(self):
        pass

    @abstractmethod
    def process(
        self, now: datetime, visible_market_state: MarketState
    ) -> list[AlgorithmEvent]:
        pass

    @abstractmethod
    def on_orders_filled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        pass
        
    @abstractmethod
    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        pass

    def make_algorithm_event(self, side: MessageDirection, size: int, price: float) -> AlgorithmEvent:
        if size <= 0:
            raise ValueError("Size must be positive")
        if price <= 0:
            raise ValueError("Price must be positive")
        return AlgorithmEvent(buy=side, size=size, price=price)
    

    
    

class MeanReversionAlgorithm(Algorithm):
    def __init__(self, window_size: int):
        self.window_size = window_size
        self.prices = []

    def process(
        self, now: datetime, visible_market_state: MarketState
    ) -> list[AlgorithmEvent]:
        snapshot = visible_market_state.latestMarketSnapshot
        if not snapshot or not snapshot.asks or not snapshot.bids:
            return []

        best_ask = snapshot.asks[0].price
        best_bid = snapshot.bids[0].price
        mid_price = (best_ask + best_bid) / 2.0

        self.prices.append(mid_price)

        if len(self.prices) > self.window_size:
            self.prices.pop(0)

        events: list[AlgorithmEvent] = []

        if len(self.prices) == self.window_size:
            moving_average = sum(self.prices) / self.window_size
            
            # Basic mean reversion logic:
            # If current price is below the moving average, we expect it to go up (buy signal)
            # If current price is above the moving average, we expect it to go down (sell signal)
            if mid_price < moving_average:
                # Signal to buy
                # Placeholder for generating a buy order AlgorithmEvent
                events.append(self.make_algorithm_event(MessageDirection.BUY, 1, mid_price))
            elif mid_price > moving_average:
                # Signal to sell
                # Placeholder for generating a sell order AlgorithmEvent
                events.append(self.make_algorithm_event(MessageDirection.SELL, 1, mid_price))

        return events

    def on_orders_filled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        # Handle order fills (e.g., update internal state, log fills, etc.)
        pass    
    
    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        # Handle order cancellations (e.g., update internal state, log cancellations, etc.)
        pass
    