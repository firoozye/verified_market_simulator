from simulator.models import Message, Snapshot


# so this can be extended later to actually do pattern
# mathcing on the orders from the algorithm
class algoMarketOrders:
    def __init__(self):
        pass

    def add_new_message(self, message: Message) -> None:
        pass

    def cross_with_market_snapshot(self, snapshot: Snapshot) -> list[int]:
        pass

    def combine_with_snapshot(self, snapshot: Snapshot) -> Snapshot:
        pass
