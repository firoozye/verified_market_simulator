import json
import logging
import sys
import os
import struct
import argparse
import math

# Set up logging to stderr so it doesn't interfere with stdout JSON pipe
logging.basicConfig(
    level=logging.INFO, stream=sys.stderr, format="%(levelname)s - %(message)s"
)

class SplineBound:
    def __init__(self, points):
        """
        points: List of (x, y) coordinates sorted by x ascending.
        x represents price deviation, y represents position limits.
        """
        self.points = sorted(points, key=lambda p: p[0])

    def evaluate(self, deviation):
        if not self.points:
            return 0.0
        
        # Clamp to bounds if out of range
        if deviation <= self.points[0][0]:
            return self.points[0][1]
        if deviation >= self.points[-1][0]:
            return self.points[-1][1]
        
        # Perform linear spline interpolation
        for i in range(len(self.points) - 1):
            x0, y0 = self.points[i]
            x1, y1 = self.points[i+1]
            if x0 <= deviation <= x1:
                if x1 == x0:
                    return y0
                t = (deviation - x0) / (x1 - x0)
                return y0 + t * (y1 - y0)
        return 0.0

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
        self.variance_window = 30
        
        # Position boundaries (M_L, M_S) and risk aversion (gamma)
        if mode == "high":
            self.risk_aversion = 0.02
            self.max_position = 1000
        else:
            self.risk_aversion = 0.10
            self.max_position = 200

        # Corridor buffer (shares) to prevent chattering/over-trading
        self.corridor_buffer = 50

        # State tracking
        self.ewma_price = None
        self.current_bar_prices = []
        self.current_bar_start_time = None
        
        self.next_order_id = 1
        self.active_orders = {}
        
        # Open CSV log file for bar-level metrics
        self.csv_path = "data/bar_logs.csv"
        os.makedirs("data", exist_ok=True)
        self.csv_file = open(self.csv_path, "w")
        self.csv_file.write("time_ns,mid_price,ewma,variance,realized_pnl,mtm_pnl,position\n")
        self.csv_file.flush()

    def process(self, state):
        market_state = state.get("market_state", {})
        bids = market_state.get("bids", [])
        asks = market_state.get("asks", [])
        time_ns = state.get("time_ns", 0)

        if not bids or not asks:
            return []

        best_bid = bids[0][0]
        best_ask = asks[0][0]
        if best_bid == 0 or best_ask == 0:
            return []

        mid_price = (best_bid + best_ask) // 2

        # Clean up active orders based on fills
        for fill in state.get("fills", []):
            if fill.get("is_fully_filled"):
                self.active_orders.pop(fill.get("order_id"), None)

        # Handle bar initialization
        if self.current_bar_start_time is None:
            self.current_bar_start_time = time_ns

        self.current_bar_prices.append(mid_price)

        algo_state = state.get("algo_state", {})
        position = algo_state.get("position", 0)
        pnl = algo_state.get("pnl", 0)

        # Check if the current bar has closed
        if time_ns >= self.current_bar_start_time + self.bar_duration_ns:
            bar_close = self.current_bar_prices[-1]
            self.bar_close_history.append(bar_close)
            if len(self.bar_close_history) > self.variance_window:
                self.bar_close_history.pop(0)

            # Update EWMA
            if self.ewma_price is None:
                self.ewma_price = bar_close
            else:
                self.ewma_price = self.alpha * bar_close + (1 - self.alpha) * self.ewma_price
            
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
            self.current_bar_prices = []
            self.current_bar_start_time = time_ns

        actions = []

        # Execute dynamic inventory bounds logic
        if self.ewma_price is not None and len(self.bar_close_history) > 2:
            deviation = mid_price - self.ewma_price
            mean = sum(self.bar_close_history) / len(self.bar_close_history)
            variance = sum((x - mean) ** 2 for x in self.bar_close_history) / len(self.bar_close_history)
            variance = max(100.0, variance)

            # Dynamic knot points: x_long = -M_L * gamma * sigma^2, x_short = M_S * gamma * sigma^2
            # Scaling price units: standard deviation is in LOBSTER format (scale down for ratio)
            x_long = -self.max_position * self.risk_aversion * (variance / 1000.0)
            x_short = self.max_position * self.risk_aversion * (variance / 1000.0)

            # Enforce non-degenerate knots
            if x_long >= x_short:
                x_long = -100.0
                x_short = 100.0

            # Define center target position Q(x)
            # Upper bound: Q_upper(x) = min(max_position, Q(x) + corridor_buffer)
            upper_points = [
                (-1000000.0, self.max_position),
                (x_long, self.max_position),
                (0.0, self.corridor_buffer),
                (x_short, -self.max_position + self.corridor_buffer),
                (1000000.0, -self.max_position + self.corridor_buffer)
            ]
            upper_curve = SplineBound(upper_points)

            # Lower bound: Q_lower(x) = max(-max_position, Q(x) - corridor_buffer)
            lower_points = [
                (-1000000.0, self.max_position - self.corridor_buffer),
                (x_long, self.max_position - self.corridor_buffer),
                (0.0, -self.corridor_buffer),
                (x_short, -self.max_position),
                (1000000.0, -self.max_position)
            ]
            lower_curve = SplineBound(lower_points)

            # Evaluate bounds
            q_upper = upper_curve.evaluate(deviation)
            q_lower = lower_curve.evaluate(deviation)

            # Half-width spread filter
            half_width = (best_ask - best_bid) // 2
            
            if abs(deviation) > half_width:
                # Under-exposed: position is below lower bound corridor. MUST BUY.
                if position < q_lower:
                    order_size = int(q_lower - position)
                    if order_size > 5:
                        actions.append({
                            "action": "SUBMIT",
                            "direction": "BUY",
                            "price": best_ask,
                            "size": min(100, order_size),
                            "order_id": self.next_order_id
                        })
                        self.active_orders[self.next_order_id] = "BUY"
                        self.next_order_id += 1

                # Over-exposed: position is above upper bound corridor. MUST SELL.
                elif position > q_upper:
                    order_size = int(position - q_upper)
                    if order_size > 5:
                        actions.append({
                            "action": "SUBMIT",
                            "direction": "SELL",
                            "price": best_bid,
                            "size": min(100, order_size),
                            "order_id": self.next_order_id
                        })
                        self.active_orders[self.next_order_id] = "SELL"
                        self.next_order_id += 1

        return actions

    def __del__(self):
        try:
            self.csv_file.close()
        except:
            pass

def main():
    parser = argparse.ArgumentParser(description="Binary EWMA Strategy with Dynamic Inventory Bounds")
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
