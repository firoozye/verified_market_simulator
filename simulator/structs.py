from dataclasses import dataclass


@dataclass(slots=True)
class Order:
    price: int
    volume: int

"""
747400,700,641700,700,754800,700,641300,300,767900,700,639300,100,769300,300,630100,700,773000,300,628800,300,773400,700,625200,700,785800,100,612500,300,787800,300,556500,100,869300,100,527500,100,887600,100,524000,200
"""

    
class Snapshot:
    @staticmethod
    def parse(snapshot_str: str) -> list[Order]:
        help = list(map(int, snapshot_str.split(',')))
        res = []
        for i in range(len(help)//2):
            price, volume = help[2*i], help[2*i+1]
            res.append(Order(price,volume))
        return res 

    @staticmethod
    def from_str(snapshot_str) -> "Snapshot":
        arr = Snapshot.parse(snapshot_str)

        b: list[Order] = []
        a: list[Order] = []

        for i in range(len(arr)):
            if i % 2 == 0:
                a.append(arr[i])
            else:
                b.append(arr[i])

        return Snapshot(b, a)

    # def __init__(self, top_orders: list[Order]):
    def __init__(self, bids: list[Order], asks: list[Order]):
        self.bids = bids
        self.asks = asks

    def __str__(self):
        return f"{self.bids[0]}, {self.asks[0]}"
    
    # Maybe implement deepcopy
    def __copy__(self):
        return Snapshot(self.bids, self.asks)
