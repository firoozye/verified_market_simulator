from abc import ABC, abstractmethod
from datetime import datetime
from typing import override

from simulator.models import (
    AlgoOrder,
    EventType,
    MessageDirection,
    Order,
    PartialMessage,
    VisibleMarketState,
)


class Algorithm(ABC):
    @abstractmethod
    def __init__(self):
        pass

    @abstractmethod
    def get_order_id(self) -> int:
        pass

    @abstractmethod
    def process(
        self,
        now: datetime,
        visible_market_state: VisibleMarketState,
        filled_orders: list[int],
    ) -> list[PartialMessage]:
        pass

    @abstractmethod
    def on_orders_filled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        pass

    @abstractmethod
    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        pass

    def make_partial_message(
        self, side: MessageDirection, size: int, price: int, event_type: EventType
    ) -> PartialMessage:
        if size <= 0:
            raise ValueError("Size must be positive")
        if price <= 0:
            raise ValueError("Price must be positive")
        return PartialMessage(
            direction=side,
            order=Order(price=price, size=size),
            order_id=self.get_order_id(),
            event_type=event_type,
        )


class MeanReversionAlgorithm(Algorithm):
    def __init__(self, window_size: int):
        self.window_size: int = window_size
        self.prices: list[float] = []
        self.order_id_counter: int = 0

    @override
    def get_order_id(self) -> int:
        self.order_id_counter += 1
        return self.order_id_counter

    @override
    def process(
        self,
        now: datetime,
        visible_market_state: VisibleMarketState,
        filled_orders: list[int],
    ) -> list[PartialMessage]:
        snapshot = visible_market_state.combined_snapshot
        if not snapshot or not snapshot.asks or not snapshot.bids:
            return []

        best_ask = snapshot.asks[0].price
        best_bid = snapshot.bids[0].price
        mid_price = (best_ask + best_bid) / 2.0

        self.prices.append(mid_price)

        if len(self.prices) > self.window_size:
            _ = self.prices.pop(0)

        events: list[PartialMessage] = []

        if len(self.prices) == self.window_size:
            moving_average = sum(self.prices) / self.window_size

            # Basic mean reversion logic:
            # If current price is below the moving average, we expect it to go up (buy signal)
            # If current price is above the moving average, we expect it to go down (sell signal)
            if mid_price < moving_average:
                # Signal to buy
                # Placeholder for generating a buy order AlgorithmEvent
                events.append(
                    self.make_partial_message(
                        MessageDirection.BUY, 1, int(mid_price), EventType.SUBMIT_ORDER
                    )
                )
            elif mid_price > moving_average:
                # Signal to sell
                # Placeholder for generating a sell order AlgorithmEvent
                events.append(
                    self.make_partial_message(
                        MessageDirection.SELL, 1, int(mid_price), EventType.SUBMIT_ORDER
                    )
                )

        return events

    @override
    def on_orders_filled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        # Handle order fills (e.g., update internal state, log fills, etc.)
        pass

    @override
    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        # Handle order cancellations (e.g., update internal state, log cancellations, etc.)
        pass
