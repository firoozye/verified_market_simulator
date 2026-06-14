from dataclasses import dataclass

from src.models import OrderWithId, PartialMessage


@dataclass(slots=True, frozen=True)
class AlgorithmState:
    cash: int
    lockedCapital: int
    available_budget: int
    orders: tuple[OrderWithId]

    def get_submited_orders(self) -> tuple[OrderWithId]:
        pass

    def get_order_with_id(self, orderId: int) -> OrderWithId:
        pass

    def add_order(self, partialMessage: PartialMessage) -> "AlgorithmState":
        pass

    def remove_order(self, orderId: int) -> "AlgorithmState":
        pass

    # just for now lets make partial message creation here
    def make_partial_message(self) -> PartialMessage:
        pass
