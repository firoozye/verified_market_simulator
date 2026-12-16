import json
import logging
import sys
import os
import struct
import argparse
import math
import scipy.special
import numpy as np

# Set up logging to stderr so it doesn't interfere with stdout JSON pipe
logging.basicConfig(
    level=logging.INFO, stream=sys.stderr, format="%(levelname)s - %(message)s"
)

class BarEwmaMeanReversionStrategy:
    def __init__(self, mode="high", bar_sec=20, half_life_min=3.0):
        # Configurable parameters
        self.bar_duration_ns = bar_sec * 1_000_000_000
        self.bar_sec = bar_sec
        self.half_life_min = half_life_min
        
        # Calculate alpha from half-life
        half_life_sec = half_life_min * 60.0
        n_half = half_life_sec / bar_sec
        self.alpha = 1.0 - (0.5 ** (1.0 / n_half))
        
        self.bar_close_history = []
        self.variance_window = 15
        
        # Position boundaries (M_L, M_S) and risk aversion (gamma)
        if mode == "high":
            self.risk_aversion = 0.02
            self.max_position = 150
        else:
            self.risk_aversion = 0.10
            self.max_position = 50

        # Corridor buffer sizes
        self.passive_buffer = 15
        self.aggressive_buffer = 45

        # State tracking
        self.ewma_price = None
        self.current_bar_weighted_prices = []
        self.current_bar_weights = []
        self.current_bar_start_time = None
        
        self.next_order_id = 1
        # Store active orders as order_id -> (direction, price, size, status, cancel_time_ns)
        self.active_orders = {}
        
        # Open CSV log file for bar-level metrics
        os.makedirs("data", exist_ok=True)
        self.csv_path = "data/bar_logs.csv"
        self.csv_file = open(self.csv_path, "w")
        self.csv_file.write("time_ns,mid_price,ewma,variance,realized_pnl,mtm_pnl,position\n")
        self.csv_file.flush()

        # Open CSV log file for individual trade executions
        self.trades_path = "data/trades_log.csv"
        self.trades_file = open(self.trades_path, "w")
        self.trades_file.write("time_ns,order_id,price_usd,size,is_fully_filled,direction\n")
        self.trades_file.flush()

    def log_trade(self, time_ns, order_id, price, size, is_fully_filled, direction):
        price_usd = price / 10000.0
        self.trades_file.write(f"{time_ns},{order_id},{price_usd:.4f},{size},{int(is_fully_filled)},{direction}\n")
        self.trades_file.flush()

    def process(self, state):
        market_state = state.get("market_state", {})
        bids = market_state.get("bids", [])
        asks = market_state.get("asks", [])
        time_ns = state.get("time_ns", 0)

        if not bids or not asks:
            return []

        best_bid = bids[0][0]
        best_bid_vol = bids[0][1]
        best_ask = asks[0][0]
        best_ask_vol = asks[0][1]
        
        if best_bid == 0 or best_ask == 0:
            return []

        mid_price = (best_bid + best_ask) // 2

        # Clean up active orders based on fills
        for fill in state.get("fills", []):
            f_oid = fill.get("order_id")
            if fill.get("is_fully_filled"):
                self.active_orders.pop(f_oid, None)
            else:
                if f_oid in self.active_orders:
                    side, price, size, status, c_time = self.active_orders[f_oid]
                    new_size = max(0, size - fill.get("filled_size", 0))
                    if new_size > 0:
                        self.active_orders[f_oid] = (side, price, new_size, status, c_time)
                    else:
                        self.active_orders.pop(f_oid, None)

        # Handle bar initialization
        if self.current_bar_start_time is None:
            self.current_bar_start_time = time_ns

        # Accumulate volume-weighted prices for the current bar
        weight = best_bid_vol + best_ask_vol
        self.current_bar_weighted_prices.append(mid_price * weight)
        self.current_bar_weights.append(weight)

        algo_state = state.get("algo_state", {})
        position = algo_state.get("position", 0)
        pnl = algo_state.get("pnl", 0)

        # Check if the current bar has closed
        if time_ns >= self.current_bar_start_time + self.bar_duration_ns:
            sum_weights = sum(self.current_bar_weights)
            if sum_weights > 0:
                bar_vwap = sum(self.current_bar_weighted_prices) / sum_weights
            else:
                bar_vwap = mid_price
                
            self.bar_close_history.append(bar_vwap)
            if len(self.bar_close_history) > self.variance_window:
                self.bar_close_history.pop(0)

            # Update EWMA
            if self.ewma_price is None:
                self.ewma_price = bar_vwap
            else:
                self.ewma_price = self.alpha * bar_vwap + (1 - self.alpha) * self.ewma_price
            
            # Calculate variance of bar close history
            variance = 5000.0
            if len(self.bar_close_history) > 1:
                mean = sum(self.bar_close_history) / len(self.bar_close_history)
                variance = sum((x - mean) ** 2 for x in self.bar_close_history) / len(self.bar_close_history)
                variance = max(100.0, variance)

            # Write bar metrics log
            mtm_pnl = pnl + position * mid_price
            self.csv_file.write(
                f"{time_ns},{mid_price},{self.ewma_price:.2f},{variance:.2f},"
                f"{pnl},{mtm_pnl},{position}\n"
            )
            self.csv_file.flush()

            # Reset bar state
            self.current_bar_weighted_prices = []
            self.current_bar_weights = []
            self.current_bar_start_time = time_ns

        actions = []

        # Prune stale active orders (drifted more than 1 cent away from touch)
        for oid, (direction, price, size, status, c_time) in list(self.active_orders.items()):
            # 1. Clean up stale PENDING_CANCEL orders after 20 microseconds flight time
            if status == "PENDING_CANCEL":
                if time_ns - c_time > 20000:  # 20 us
                    self.active_orders.pop(oid, None)
                continue
                
            # 2. Check if active order is stale and needs cancellation (symmetric touch tracking)
            is_stale = False
            if direction == "BUY":
                if abs(price - best_bid) > 100:  # 1 cent
                    is_stale = True
            elif direction == "SELL":
                if abs(price - best_ask) > 100:  # 1 cent
                    is_stale = True
                
            if is_stale:
                actions.append({
                    "action": "CANCEL",
                    "direction": direction,
                    "price": price,
                    "size": size,
                    "order_id": oid
                })
                # Mark as PENDING_CANCEL instead of popping immediately
                self.active_orders[oid] = (direction, price, size, "PENDING_CANCEL", time_ns)

        # Execute Dawson-based optimal position controller and asymmetric quoting
        if self.ewma_price is not None and len(self.bar_close_history) > 2:
            deviation = mid_price - self.ewma_price
            mean = sum(self.bar_close_history) / len(self.bar_close_history)
            variance = sum((x - mean) ** 2 for x in self.bar_close_history) / len(self.bar_close_history)
            variance = max(100.0, variance)
            sigma = math.sqrt(variance)

            # Dawson peaks at 0.92411. We scale so that this peak corresponds
            # to the optimal entry threshold of 1.06 * sigma.
            denom = 1.06 * sigma
            z = (deviation / denom) * 0.92411 if denom > 0 else 0.0

            # Evaluate Dawson function
            d_val = scipy.special.dawsn(abs(z))
            
            # Normalize by peak Dawson value (~0.541044) to scale maximum target position to max_position
            norm_factor = 0.541044
            ratio = d_val / norm_factor
            
            sign = 1.0 if deviation > 0 else -1.0 if deviation < 0 else 0.0
            target_pos = -sign * self.max_position * ratio
            
            # 1. Passive Corridor Bounds
            q_upper_pass = min(self.max_position, target_pos + self.passive_buffer)
            q_lower_pass = max(-self.max_position, target_pos - self.passive_buffer)

            # 2. Aggressive Corrective Thresholds
            q_upper_aggr = min(self.max_position, target_pos + self.aggressive_buffer)
            q_lower_aggr = max(-self.max_position, target_pos - self.aggressive_buffer)

            # Calculate virtual position (current position + pending buys - pending sells)
            pending_buy_qty = sum(size for (side, price, size, status, t) in self.active_orders.values() if side == "BUY")
            pending_sell_qty = sum(size for (side, price, size, status, t) in self.active_orders.values() if side == "SELL")
            virtual_pos = position + pending_buy_qty - pending_sell_qty

            # Action Mapping based on Asymmetric Quoting & Skewing:
            if virtual_pos < q_lower_aggr:
                # Case 1: Critical Short - MUST BUY aggressively (cross the spread)
                order_size = int(q_lower_pass - virtual_pos)
                if order_size > 5:
                    exec_size = min(100, order_size)
                    actions.append({
                        "action": "SUBMIT",
                        "direction": "BUY",
                        "price": best_ask,
                        "size": exec_size,
                        "order_id": self.next_order_id
                    })
                    self.active_orders[self.next_order_id] = ("BUY", best_ask, exec_size, "ACTIVE", 0)
                    self.next_order_id += 1
                        
            elif virtual_pos > q_upper_aggr:
                # Case 2: Critical Long - MUST SELL aggressively (cross the spread)
                order_size = int(virtual_pos - q_upper_pass)
                if order_size > 5:
                    exec_size = min(100, order_size)
                    actions.append({
                        "action": "SUBMIT",
                        "direction": "SELL",
                        "price": best_bid,
                        "size": exec_size,
                        "order_id": self.next_order_id
                    })
                    self.active_orders[self.next_order_id] = ("SELL", best_bid, exec_size, "ACTIVE", 0)
                    self.next_order_id += 1
                        
            else:
                # Case 3: Inside Safe Inventory Corridor - Passive Market Making & Skewing
                quote_size = 10
                
                # Manage Passive Bid placement: Only quote buy if we aren't already leaning too long
                if virtual_pos <= q_upper_pass:
                    has_bid = any(side == "BUY" for (side, price, size, status, t) in self.active_orders.values() if status == "ACTIVE")
                    if not has_bid:
                        if virtual_pos + quote_size <= self.max_position:
                            actions.append({
                                "action": "SUBMIT",
                                "direction": "BUY",
                                "price": best_bid,
                                "size": quote_size,
                                "order_id": self.next_order_id
                            })
                            self.active_orders[self.next_order_id] = ("BUY", best_bid, quote_size, "ACTIVE", 0)
                            self.next_order_id += 1

                # Manage Passive Ask placement: Only quote sell if we aren't already leaning too short
                if virtual_pos >= q_lower_pass:
                    has_ask = any(side == "SELL" for (side, price, size, status, t) in self.active_orders.values() if status == "ACTIVE")
                    if not has_ask:
                        if virtual_pos - quote_size >= -self.max_position:
                            actions.append({
                                "action": "SUBMIT",
                                "direction": "SELL",
                                "price": best_ask,
                                "size": quote_size,
                                "order_id": self.next_order_id
                            })
                            self.active_orders[self.next_order_id] = ("SELL", best_ask, quote_size, "ACTIVE", 0)
                            self.next_order_id += 1

        return actions

    def __del__(self):
        try:
            self.csv_file.close()
            self.trades_file.close()
        except:
            pass

def main():
    parser = argparse.ArgumentParser(description="Binary EWMA Strategy with Dawson-based Position Controller")
    parser.add_argument("mode", choices=["high", "low"], default="high", help="Strategy allocation mode")
    parser.add_argument("--bar-sec", type=int, default=20, help="Bar size in seconds")
    parser.add_argument("--half-life-min", type=float, default=3.0, help="EWMA half-life in minutes")
    args = parser.parse_args(sys.argv[1:])
        
    strategy = BarEwmaMeanReversionStrategy(mode=args.mode, bar_sec=args.bar_sec, half_life_min=args.half_life_min)
    logging.info(f"Starting EWMA Mean Reversion (Binary) | Mode: {args.mode} | Bar: {args.bar_sec}s | Half-Life: {args.half_life_min}m (Alpha: {strategy.alpha:.4f})")

    # 82-byte market state update struct: =Bbqqqqqqqqqq
    struct_format = "=Bbqqqqqqqqqq"
    struct_size = struct.calcsize(struct_format)
    
    while True:
        raw_update = sys.stdin.buffer.read(struct_size)
        if not raw_update or len(raw_update) < struct_size:
            break
            
        event_type, side, time_ns, oid, size, price, bid, bid_vol, ask, ask_vol, position, pnl = struct.unpack(struct_format, raw_update)
        
        # Read fills
        raw_num_fills = sys.stdin.buffer.read(4)
        if not raw_num_fills or len(raw_num_fills) < 4:
            break
        num_fills = struct.unpack("=i", raw_num_fills)[0]
        
        fills = []
        for _ in range(num_fills):
            raw_fill = sys.stdin.buffer.read(25)
            is_full, f_oid, f_sz, f_price = struct.unpack("=Bqqq", raw_fill)
            
            # Determine direction of fill
            direction = strategy.active_orders.get(f_oid, ("UNKNOWN", 0, 0, "ACTIVE", 0))[0]
            
            # Log the trade execution
            strategy.log_trade(time_ns, f_oid, f_price, f_sz, is_full, direction)
            
            fills.append({
                "order_id": f_oid,
                "filled_size": f_sz,
                "price": f_price,
                "is_fully_filled": bool(is_full)
            })
            
        state = {
            "time_ns": time_ns,
            "market_state": {
                "bids": [[bid, bid_vol]],
                "asks": [[ask, ask_vol]]
            },
            "algo_state": {
                "position": position,
                "pnl": pnl
            },
            "fills": fills
        }
        
        actions = strategy.process(state)
        
        # Write back actions
        sys.stdout.buffer.write(struct.pack("=i", len(actions)))
        for action in actions:
            act_type = 1 if action["action"] == "SUBMIT" else 2 if action["action"] == "CANCEL" else 3
            direction = 1 if action["direction"] == "BUY" else -1
            sys.stdout.buffer.write(struct.pack("=Bbqqq", act_type, direction, action["order_id"], action["price"], action["size"]))
        sys.stdout.buffer.flush()

if __name__ == "__main__":
    main()
