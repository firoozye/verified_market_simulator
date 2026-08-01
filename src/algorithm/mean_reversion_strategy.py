import math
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


@dataclass(slots=True, frozen=True)
class MeanReversionState:
    # Hyperparameters (similar to sportb.tl config)
    svol_tau: float = 30.0               # Short-term volume window (seconds)
    lvol_tau: float = 300.0              # Long-term volume window (seconds)
    w_tau: float = 600.0                 # Mid-price EWMA window (seconds)
    pvar_tau: float = 1200.0             # Mid-price variance window (seconds)
    risk_aversion: float = 0.05          # Gamma (risk aversion multiplier)
    half_width_multiplier: float = 1.5   # Volatility spread multiplier
    min_half_width_ticks: int = 5        # Minimum spread in ticks
    max_position: int = 1000             # Maximum position limit
    quote_size: int = 10                 # Size of the limit orders to quote

    # Running State Variables
    svol: float = 100.0                  # Short-term volume
    lvol: float = 100.0                  # Long-term volume
    w: float | None = None               # EWMA log mid-price
    pvar: float = 1e-5                   # Price variance
    next_order_id: int = 1

    # Track pending active orders: (order_id, direction, order_object, age_in_ticks)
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
        mid_price = (best_bid + best_ask) / 2.0
        log_mid = math.log(mid_price)

        current_position = algorithmRiskState.stats.position

        # 1. Update Volume Tracking
        interval_vol = float(market_bar.volume) if (market_bar is not None) else 0.0
        dt = 1.0  # Wakeup period is 1 second

        svol_fact = math.exp(-dt / state.svol_tau)
        lvol_fact = math.exp(-dt / state.lvol_tau)

        new_svol = svol_fact * state.svol + (1.0 - svol_fact) * interval_vol
        new_lvol = lvol_fact * state.lvol + (1.0 - lvol_fact) * interval_vol

        # Compute volume-ratio scaling factor
        nvol = new_svol / max(new_lvol, 1e-5)
        nvol = max(0.2, min(5.0, nvol))  # Clamp to a stable range

        # 2. Update Log Price EWMA (Volume-Scaled Adaptation Speed)
        w_prev = state.w if state.w is not None else log_mid
        w_fact = math.exp(-dt / (state.w_tau / nvol))
        new_w = w_fact * w_prev + (1.0 - w_fact) * log_mid

        # 3. Update Log Price Variance and Volatility
        dlog = log_mid - new_w
        pvar_fact = math.exp(-dt / state.pvar_tau)
        new_pvar = pvar_fact * state.pvar + (1.0 - pvar_fact) * (dlog ** 2)
        vol = math.sqrt(max(new_pvar, 1e-8))

        # 4. Calculate Reservation Price (Inventory-Adjusted Fair Value)
        # R_log = w - q * risk_aversion * vol^2
        r_log = new_w - current_position * state.risk_aversion * (vol ** 2)
        res_price = math.exp(r_log)

        # 5. Calculate Spreads and Quote Prices
        # Volatility-scaled spread, bounded by a minimum tick size
        half_width_log = max(state.min_half_width_ticks / mid_price, state.half_width_multiplier * vol)
        
        bid_price = int(round(res_price * math.exp(-half_width_log)))
        ask_price = int(round(res_price * math.exp(half_width_log)))

        # Ensure we place passive limit orders that do not immediately cross the book
        bid_price = min(bid_price, best_bid)
        ask_price = max(ask_price, best_ask)

        messages: list[PartialMessage] = []
        new_active_orders: list[tuple[int, MessageDirection, Order, int]] = []
        current_order_id = state.next_order_id

        # Cancel all previous active quotes (we re-calculate quotes dynamically every tick)
        for order_id, direction, order, age in state.active_orders:
            cancel_intent = PartialMessage(
                event_type=EventType.CANCEL,
                order=order,
                direction=direction,
                order_id=order_id,
            )
            messages.append(cancel_intent)

        # Place new passive Bid limit order if below max long limit
        if current_position + state.quote_size <= state.max_position:
            order_bid = Order(size=state.quote_size, price=bid_price)
            bid_intent = PartialMessage(
                event_type=EventType.SUBMIT_ORDER,
                order=order_bid,
                direction=MessageDirection.BUY,
                order_id=current_order_id,
            )
            if algorithmRiskState.check_risk(bid_intent, time):
                messages.append(bid_intent)
                new_active_orders.append((current_order_id, MessageDirection.BUY, order_bid, 0))
                current_order_id += 1

        # Place new passive Ask limit order if above max short limit
        if current_position - state.quote_size >= -state.max_position:
            order_ask = Order(size=state.quote_size, price=ask_price)
            ask_intent = PartialMessage(
                event_type=EventType.SUBMIT_ORDER,
                order=order_ask,
                direction=MessageDirection.SELL,
                order_id=current_order_id,
            )
            if algorithmRiskState.check_risk(ask_intent, time):
                messages.append(ask_intent)
                new_active_orders.append((current_order_id, MessageDirection.SELL, order_ask, 0))
                current_order_id += 1

        updated_state = replace(
            state,
            svol=new_svol,
            lvol=new_lvol,
            w=new_w,
            pvar=new_pvar,
            next_order_id=current_order_id,
            active_orders=tuple(new_active_orders),
        )

        return messages, updated_state

    @override
    def on_filled_order(
        self, state: MeanReversionState, filledOrder: int
    ) -> MeanReversionState:
        new_active = tuple(o for o in state.active_orders if o[0] != filledOrder)
        return replace(state, active_orders=new_active)

    @override
    def on_partial_filled_order(
        self, state: MeanReversionState, filledOrder: int
    ) -> MeanReversionState:
        return state

    @override
    def on_cancelled_order(
        self, state: MeanReversionState, cancelledOrder: int
    ) -> MeanReversionState:
        new_active = tuple(o for o in state.active_orders if o[0] != cancelledOrder)
        return replace(state, active_orders=new_active)
