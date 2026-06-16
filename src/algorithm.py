from abc import ABC, abstractmethod
from datetime import datetime
from typing import override

from src.market_bar import MarketBar
from src.models import (
    AlgoOrder,
    EventType,
    MessageDirection,
    Order,
    PartialMessage,
    VisibleMarketState,
)

STARTING_BUDGET = 1000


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
        market_bar: MarketBar | None,
    ) -> list[PartialMessage]:
        pass

    @abstractmethod
    def on_orders_filled(self, now: datetime, filled_orders: list[int]) -> None:
        pass

    @abstractmethod
    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        pass

    def make_partial_message(
        self, side: MessageDirection, order: Order, event_type: EventType
    ) -> PartialMessage:
        if order.size <= 0:
            raise ValueError("Size must be positive")
        if order.price <= 0:
            raise ValueError("Price must be positive")
        return PartialMessage(
            direction=side,
            order=order,
            order_id=self.get_order_id(),
            event_type=event_type,
        )


class MeanReversionAlgorithm(Algorithm):
    def __init__(self, window_size: int):
        self.window_size = window_size
        self.prices = []
        self.order_id_counter = 0
        self.risk_position_cnt = 0
        self.position_cnt = 0
        self.risk_budget = STARTING_BUDGET * 10000  # random value
        self.budget = STARTING_BUDGET * 10000
        self.position: dict[int, PartialMessage] = {}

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
        market_bar: MarketBar | None,
    ) -> list[PartialMessage]:
        self.on_orders_filled(now, filled_orders)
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
        new_order = Order(1, int(mid_price))
        if len(self.prices) == self.window_size:
            moving_average = sum(self.prices) / self.window_size

            # Basic mean reversion logic:
            # ============================
            # If current price is below the moving average, we expect it to go
            # up (buy signal)
            # If current price is above the moving average, we expect it to go
            # down (sell signal)
            if mid_price < moving_average:
                # Signal to buy
                # Placeholder for generating a buy order AlgorithmEvent
                message = self.make_partial_message(
                    MessageDirection.BUY, new_order, EventType.SUBMIT_ORDER
                )
                if self.evaluate_risk_level(message):
                    self.position[message.order_id] = message
                    events.append(message)
            elif mid_price > moving_average:
                # Signal to sell
                # Placeholder for generating a sell order AlgorithmEvent
                message = self.make_partial_message(
                    MessageDirection.SELL, new_order, EventType.SUBMIT_ORDER
                )
                if self.evaluate_risk_level(message):
                    self.position[message.order_id] = message
                    events.append(message)

        return events

    def evaluate_risk_level(self, message: PartialMessage) -> bool:
        order = message.order
        if (
            message.direction == MessageDirection.SELL
            and order.size <= self.risk_position_cnt
        ):
            self.risk_position_cnt -= order.size
            return True
        if (
            message.direction == MessageDirection.BUY
            and order.size * order.price <= self.risk_budget
        ):
            self.risk_budget -= order.size * order.price
            return True
        return False

    def on_orders_filled(self, now: datetime, filled_orders: list[int]) -> None:
        for fill in filled_orders:
            mess: PartialMessage = self.position[fill]
            order = mess.order
            del self.position[fill]
            if mess.direction == MessageDirection.SELL:
                self.budget += order.price * order.size
                self.risk_budget += order.price * order.size
                self.position_cnt -= order.size
            else:
                self.budget -= order.size * order.price
                self.position_cnt += order.size
                self.risk_position_cnt += order.size

    def on_orders_canceled(self, now: datetime, order: tuple[AlgoOrder, ...]) -> None:
        # Handle order cancellations (e.g., update internal state, log cancellations,
        # etc.)
        pass
