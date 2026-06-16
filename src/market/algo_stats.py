from dataclasses import dataclass


@dataclass(slots=True, frozen=True)
class Pnl:
    pnl: int = 0
