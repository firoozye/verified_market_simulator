from abc import ABC, abstractmethod
from typing import Generic, TypeVar

from src.algorithm.algorithm_risk_state import AlgorithmRiskState
from src.models.models import PartialMessage, VisibleMarketState

UserState = TypeVar("UserState")


class Algorithm(ABC, Generic[UserState]):
    def internal_process(
        self,
        state: UserState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
    ) -> tuple[list[PartialMessage], UserState, AlgorithmRiskState]:
        messages, newState = self.process(state, visibleMarketState, algorithmRiskState)
        for message in messages:
            algorithmRiskState = algorithmRiskState.add_new_message(message)
        return messages, newState, algorithmRiskState

    def internal_on_filled_orders(
        self,
        state: UserState,
        filledOrders: list[int],
        algorithmRiskState: AlgorithmRiskState,
    ) -> tuple[UserState, AlgorithmRiskState]:
        newState = state
        for orderId in filledOrders:
            newState = self.on_filled_order(newState, orderId)
            algorithmRiskState = algorithmRiskState.on_filled_order(orderId)
        return newState, algorithmRiskState

    def internal_on_cancelled_order(
        self,
        state: UserState,
        cancelledOrders: list[int],
        algorithmRiskState: AlgorithmRiskState,
    ) -> tuple[UserState, AlgorithmRiskState]:
        newState = state
        for orderId in cancelledOrders:
            newState = self.on_cancelled_order(newState, orderId)
            algorithmRiskState = algorithmRiskState.on_cancelled_order(orderId)
        return newState, algorithmRiskState

    @abstractmethod
    def process(
        self,
        state: UserState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
    ) -> tuple[list[PartialMessage], UserState]:
        pass

    @abstractmethod
    def on_filled_order(self, state: UserState, filledOrder: int) -> UserState:
        pass

    @abstractmethod
    def on_cancelled_order(self, state: UserState, cancelledOrder: int) -> UserState:
        pass
