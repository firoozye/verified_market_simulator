from dataclasses import dataclass, replace
from typing import override

from src.algorithm.algorithm import Algorithm
from src.algorithm.algorithm_risk_state import AlgorithmRiskState
from src.models.models import (
    EventType,
    MessageDirection,
    Order,
    PartialMessage,
    VisibleMarketState,
)


@dataclass(slots=True, frozen=True)
class MeanReversionState:
    window_size: int = 20
    deviation_threshold: int = int(0.3 * 10000)
    order_size: int = 20
    price_history: tuple[int, ...] = ()
    next_order_id: int = 1


class MeanReversionStrategy(Algorithm[MeanReversionState]):
    """Done using AI, cause I couldn't be asked so keep in mind. But just this strategy nothing else"""

    @override
    def process(
        self,
        state: MeanReversionState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
    ) -> tuple[list[PartialMessage], MeanReversionState]:
        snapshot = visibleMarketState.combined_snapshot

        # Require a valid two-sided market to calculate mid-price
        if not snapshot.bids or not snapshot.asks:
            return [], state

        best_bid = snapshot.bids[0].price
        best_ask = snapshot.asks[0].price
        mid_price = (best_bid + best_ask) // 2

        # Update historical price state
        new_history = state.price_history + (mid_price,)
        if len(new_history) > state.window_size:
            new_history = new_history[1:]

        updated_state = replace(state, price_history=new_history)

        # Wait for the moving average window to fill
        if len(new_history) < state.window_size:
            return [], updated_state

        sma = sum(new_history) / state.window_size
        messages = []
        current_order_id = updated_state.next_order_id

        # Deviation logic
        if mid_price < sma - state.deviation_threshold:
            # Undervalued: Execute aggressive buy by crossing the spread
            intent = PartialMessage(
                event_type=EventType.SUBMIT_ORDER,
                order=Order(size=state.order_size, price=best_ask),
                direction=MessageDirection.BUY,
                order_id=current_order_id,
            )
            if algorithmRiskState.check_risk(intent):
                messages.append(intent)
                current_order_id += 1

        elif mid_price > sma + state.deviation_threshold:
            # Overvalued: Execute aggressive sell by crossing the spread
            intent = PartialMessage(
                event_type=EventType.SUBMIT_ORDER,
                order=Order(size=state.order_size, price=best_bid),
                direction=MessageDirection.SELL,
                order_id=current_order_id,
            )
            if algorithmRiskState.check_risk(intent):
                messages.append(intent)
                current_order_id += 1

        final_state = replace(updated_state, next_order_id=current_order_id)
        return messages, final_state

    @override
    def on_filled_order(
        self, state: MeanReversionState, filledOrder: int
    ) -> MeanReversionState:
        return state

    @override
    def on_cancelled_order(
        self, state: MeanReversionState, cancelledOrder: int
    ) -> MeanReversionState:
        return state
