from dataclasses import dataclass

from src.models.models import EventType, PartialMessage


@dataclass(slots=True, frozen=True)
class MarketBar:
    open_px: int
    high_px: int
    low_px: int
    close_px: int
    volume: int
    trade_count: int

    @staticmethod
    def create_from_message(message: PartialMessage) -> "MarketBar | None":
        match message.event_type:
            case (
                EventType.EXECUTE_VISIBLE
                | EventType.EXECUTE_HIDDEN
                | EventType.CROSS_TRADE
            ):
                return MarketBar(
                    open_px=message.order.price,
                    high_px=message.order.price,
                    low_px=message.order.price,
                    close_px=message.order.price,
                    volume=message.order.size,
                    trade_count=1,
                )
            case _:
                return None

    def add_new_message(self, message: PartialMessage) -> "MarketBar":
        match message.event_type:
            case (
                EventType.EXECUTE_VISIBLE
                | EventType.EXECUTE_HIDDEN
                | EventType.CROSS_TRADE
            ):
                return MarketBar(
                    open_px=self.open_px,
                    high_px=max(self.high_px, message.order.price),
                    low_px=min(self.low_px, message.order.price),
                    close_px=message.order.price,
                    volume=self.volume + message.order.size,
                    trade_count=self.trade_count + 1,
                )
            case _:
                return self
