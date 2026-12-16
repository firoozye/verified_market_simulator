from abc import ABC, abstractmethod
from datetime import datetime
from typing import Generic, TypeVar

from src.market_bar import MarketBar
from src.models import PartialMessage, VisibleMarketState
from src.models.models import ExecutedOrderReport, OrderState

from .algorithm_risk_state import AlgorithmRiskState

UserState = TypeVar("UserState")


class Algorithm(ABC, Generic[UserState]):
    def internal_process(
        self,
        state: UserState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
        market_bar: MarketBar | None,
        time: datetime,
    ) -> tuple[list[PartialMessage], UserState, AlgorithmRiskState]:
        messages, newState = self.process(
            state, visibleMarketState, algorithmRiskState, market_bar, time
        )
        for message in messages:
            algorithmRiskState = algorithmRiskState.add_new_message(message, time)
        return messages, newState, algorithmRiskState

    def internal_on_filled_orders(
        self,
        state: UserState,
        filled_orders: list[int],
        algorithm_risk_state: AlgorithmRiskState,
    ) -> tuple[UserState, AlgorithmRiskState]:
        new_state = state
        for orderId in filled_orders:
            new_state = self.on_filled_order(new_state, orderId)
            algorithm_risk_state = algorithm_risk_state.on_filled_order(orderId)
        return new_state, algorithm_risk_state

    def internal_on_fill_reports(
        self,
        state: UserState,
        fill_reports: list[ExecutedOrderReport],
        algorithm_risk_state: AlgorithmRiskState,
    ) -> tuple[UserState, AlgorithmRiskState]:
        new_state = state
        for report in fill_reports:
            algorithm_risk_state = algorithm_risk_state.on_fill_report(
                report.order_id,
                report.filled_size,
                report.order_state,
            )
            if report.order_state == OrderState.FILLED:
                new_state = self.on_filled_order(new_state, report.order_id)
            elif report.order_state == OrderState.PARTIALLY_FILLED:
                new_state = self.on_partial_filled_order(new_state, report.order_id)
        return new_state, algorithm_risk_state

    def internal_on_cancelled_order(
        self,
        state: UserState,
        cancelled_orders: list[int],
        algorithm_risk_state: AlgorithmRiskState,
    ) -> tuple[UserState, AlgorithmRiskState]:
        new_state = state
        for orderId in cancelled_orders:
            new_state = self.on_cancelled_order(new_state, orderId)
            algorithm_risk_state = algorithm_risk_state.on_cancelled_order(orderId)
        return new_state, algorithm_risk_state

    @abstractmethod
    def process(
        self,
        state: UserState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
        market_bar: MarketBar | None,
        time: datetime,
    ) -> tuple[list[PartialMessage], UserState]:
        pass

    @abstractmethod
    def on_filled_order(self, state: UserState, filledOrder: int) -> UserState:
        pass

    @abstractmethod
    def on_partial_filled_order(self, state: UserState, filledOrder: int) -> UserState:
        pass

    @abstractmethod
    def on_cancelled_order(self, state: UserState, cancelledOrder: int) -> UserState:
        pass
