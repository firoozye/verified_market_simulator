from dataclasses import dataclass

from src.models.models import OrderWithId, PartialMessage


@dataclass(slots=True, frozen=True)
class AlgorithmState:
    capital: int
    lockedCapital: int = 0
    position: int = 0
    lockedPosition: int = 0
    buy_orders: tuple[OrderWithId, ...] = ()
    sell_order: tuple[OrderWithId, ...] = ()

    def get_budget(self) -> int:
        return self.capital - self.lockedCapital

    def get_selling_power(self) -> int:
        return self.position - self.lockedPosition

    # throws exception when no order with orderId can be found
    def get_order_with_id(self, orderId: int) -> OrderWithId:
        for order in self.orders:
            if order.order_id == orderId:
                return order
        raise ValueError(f"No order with id: {orderId}")

    def add_order(self, partialMessage: PartialMessage) -> "AlgorithmState":
        

    def remove_order(self, orderId: int) -> "AlgorithmState":
        pass

    # just for now lets make partial message creation here
    def make_partial_message(self) -> PartialMessage:
        pass
