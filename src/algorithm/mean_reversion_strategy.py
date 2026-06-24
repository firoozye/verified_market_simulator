from dataclasses import dataclass, replace
from datetime import datetime
from typing import override

from src.market_bar import MarketBar
from src.models import (
    EventType,
    MessageDirection,
    Order,
    PartialMessage,
    VisibleMarketState,
)

from .algorithm import Algorithm
from .algorithm_risk_state import AlgorithmRiskState

"""DONE BY AI - WILL REWRITE SOMETIME"""


@dataclass(slots=True, frozen=True)
class MeanReversionState:
    window_size: int = 1000
    deviation_threshold: int = int(0.6 * 10000)

    # Dynamic Sizing: Buy using 20% of available budget
    capital_fraction: float = 0.02
    # Time-to-Live for orders in ticks before they are considered stale
    max_order_age: int = 5

    price_history: tuple[int, ...] = ()
    next_order_id: int = 1

    # Track pending orders as: (order_id, direction, order_object, age_in_ticks)
    active_orders: tuple[tuple[int, MessageDirection, Order, int], ...] = ()


class MeanReversionStrategy(Algorithm[MeanReversionState]):
    @override
    def process(
        self,
        state: MeanReversionState,
        visibleMarketState: VisibleMarketState,
        algorithmRiskState: AlgorithmRiskState,
        market_bar: MarketBar | None,
        time: datetime,
    ) -> tuple[list[PartialMessage], MeanReversionState]:
        snapshot = visibleMarketState.combined_snapshot

        # Require a valid two-sided market to calculate mid-price
        if not snapshot.bids or not snapshot.asks:
            return [], state

        best_bid = snapshot.bids[0].price
        best_ask = snapshot.asks[0].price
        mid_price = (best_bid + best_ask) // 2

        messages: list[PartialMessage] = []
        new_active_orders: list[tuple[int, MessageDirection, Order, int]] = []

        # 1. Evaluate Stale Orders and Send Cancels
        for order_id, direction, order, age in state.active_orders:
            if age >= state.max_order_age:
                # Order is stale, issue a CANCEL to free up risk limits
                cancel_intent = PartialMessage(
                    event_type=EventType.CANCEL,
                    order=order,
                    direction=direction,
                    order_id=order_id,
                )
                messages.append(cancel_intent)
                # Omitted from new_active_orders because we're cancelling it
            else:
                # Keep tracking, increment age
                new_active_orders.append((order_id, direction, order, age + 1))

        # Update historical price state
        new_history = state.price_history + (mid_price,)
        if len(new_history) > state.window_size:
            new_history = new_history[1:]

        updated_state = replace(state, price_history=new_history)

        # Wait for the moving average window to fill
        if len(new_history) < state.window_size:
            final_state = replace(updated_state, active_orders=tuple(new_active_orders))
            return messages, final_state

        sma = sum(new_history) / state.window_size
        current_order_id = updated_state.next_order_id

        # 2. Deviation Logic with Dynamic Position Sizing
        if mid_price < sma - state.deviation_threshold:
            # Undervalued: Execute aggressive buy, scaling into position
            available_budget = algorithmRiskState.stats.get_budget
            target_spend = int(available_budget * state.capital_fraction)
            size = target_spend // best_ask

            if size > 0:
                order = Order(size=size, price=best_ask)
                intent = PartialMessage(
                    event_type=EventType.SUBMIT_ORDER,
                    order=order,
                    direction=MessageDirection.BUY,
                    order_id=current_order_id,
                )
                if algorithmRiskState.check_risk(intent, time):
                    messages.append(intent)
                    new_active_orders.append(
                        (current_order_id, MessageDirection.BUY, order, 0)
                    )
                    current_order_id += 1

        elif mid_price > sma + state.deviation_threshold:
            # Overvalued: Execute aggressive sell, dumping current held position
            available_position = algorithmRiskState.stats.get_selling_power
            size = available_position  # Sell our entire free position

            if size > 0:
                order = Order(size=size, price=best_bid)
                intent = PartialMessage(
                    event_type=EventType.SUBMIT_ORDER,
                    order=order,
                    direction=MessageDirection.SELL,
                    order_id=current_order_id,
                )
                if algorithmRiskState.check_risk(intent, time):
                    messages.append(intent)
                    new_active_orders.append(
                        (current_order_id, MessageDirection.SELL, order, 0)
                    )
                    current_order_id += 1

        final_state = replace(
            updated_state,
            next_order_id=current_order_id,
            active_orders=tuple(new_active_orders),
        )
        return messages, final_state

    @override
    def on_filled_order(
        self, state: MeanReversionState, filledOrder: int
    ) -> MeanReversionState:
        # Drop the order from tracking so we don't try to cancel it later
        new_active = tuple(o for o in state.active_orders if o[0] != filledOrder)
        return replace(state, active_orders=new_active)

    @override
    def on_partial_filled_order(
        self, state: MeanReversionState, filledOrder: int
    ) -> MeanReversionState:
        # Keep partially filled orders active until fully filled or cancelled.
        return state

    @override
    def on_cancelled_order(
        self, state: MeanReversionState, cancelledOrder: int
    ) -> MeanReversionState:
        # Drop the order from tracking since the exchange confirmed its cancellation
        new_active = tuple(o for o in state.active_orders if o[0] != cancelledOrder)
        return replace(state, active_orders=new_active)
