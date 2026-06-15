from abc import ABC, abstractmethod
from typing import Generic, TypeVar

from src.algorithm.algorithm_state import AlgorithmState
from src.models.models import PartialMessage, VisibleMarketState

State = TypeVar("State", bound=AlgorithmState)


class Algorithm(ABC, Generic[State]):
    def internal_process(
        self, state: State, visibleMarketState: VisibleMarketState
    ) -> tuple[list[PartialMessage], State]:
        return self.process(state, visibleMarketState)

    def internal_on_filled_orders(self, state: State, filledOrders: list[int]) -> State:
        # logic logic
        for order_id in filledOrders:
            state = self.on_filled_order(state, order_id)
        return state

    def internal_on_cancelled_order(
        self, state: State, cancelledOrders: list[int]
    ) -> State:
        # logic logic
        for order_id in cancelledOrders:
            state = self.on_cancelled_order(state, order_id)
        return state

    @abstractmethod
    def process(
        self, state: State, visibleMarketState: VisibleMarketState
    ) -> tuple[list[PartialMessage], State]:
        pass

    @abstractmethod
    def on_filled_order(self, state: State, filledOrder: int) -> State:
        pass

    @abstractmethod
    def on_cancelled_order(self, state: State, cancelledOrder: int) -> State:
        pass
