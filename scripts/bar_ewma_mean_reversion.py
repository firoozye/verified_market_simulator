import json
import logging
import sys
import os
import struct

# Set up logging to stderr so it doesn't interfere with stdout JSON pipe
logging.basicConfig(
    level=logging.INFO, stream=sys.stderr, format="%(levelname)s - %(message)s"
)

class BarEwmaMeanReversionStrategy:
    def __init__(self, mode="high"):
        # 1-minute bar size in nanoseconds
        self.bar_duration_ns = 60_000_000_000
        self.alpha = 0.1
        self.bar_close_history = []
        self.variance_window = 100
        
        # Risk aversion (lambda) and position limits (q_max) for high vs low allocation
        if mode == "high":
            self.risk_aversion = 0.05
            self.max_position = 1000
        else:
            self.risk_aversion = 0.20
            self.max_position = 200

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

        # Check if the current 1-minute bar has closed
        if time_ns >= self.current_bar_start_time + self.bar_duration_ns:
            # Calculate bar close price
            bar_close = self.current_bar_prices[-1]
            self.bar_close_history.append(bar_close)
            if len(self.bar_close_history) > self.variance_window:
                self.bar_close_history.pop(0)

            # Update EWMA
            if self.ewma_price is None:
                self.ewma_price = bar_close
            else:
                self.ewma_price = self.alpha * bar_close + (1 - self.alpha) * self.ewma_price
            
            # Calculate variance
            variance = 10000.0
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

        # Execute mean-reversion logic with mu/(lambda*sigma^2) sizing
        if self.ewma_price is not None and len(self.bar_close_history) > 5:
            deviation = mid_price - self.ewma_price
            mean = sum(self.bar_close_history) / len(self.bar_close_history)
            variance = sum((x - mean) ** 2 for x in self.bar_close_history) / len(self.bar_close_history)
            variance = max(100.0, variance)

            target_pos = -deviation / (self.risk_aversion * variance)
            target_pos = int(target_pos * 1000)
            target_pos = max(-self.max_position, min(self.max_position, target_pos))

            # Half-width spread filter
            half_width = (best_ask - best_bid) // 2
            if abs(deviation) > half_width:
                order_size = target_pos - position
                
                if order_size > 10 and position < self.max_position:
                    actions.append({
                        "action": "SUBMIT",
                        "direction": "BUY",
                        "price": best_ask,
                        "size": min(100, order_size),
                        "order_id": self.next_order_id
                    })
                    self.active_orders[self.next_order_id] = "BUY"
                    self.next_order_id += 1
                    
                elif order_size < -10 and position > -self.max_position:
                    actions.append({
                        "action": "SUBMIT",
                        "direction": "SELL",
                        "price": best_bid,
                        "size": min(100, abs(order_size)),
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
    mode = "high"
    if len(sys.argv) > 1 and sys.argv[1] in ["high", "low"]:
        mode = sys.argv[1]
        
    strategy = BarEwmaMeanReversionStrategy(mode=mode)
    logging.info(f"Starting EWMA Mean Reversion Strategy in {mode}-alloc mode (Binary Protocol)")

    # 82-byte market state update struct: =Bbqqqqqqqqqq
    struct_format = "=Bbqqqqqqqqqq"
    struct_size = struct.calcsize(struct_format)
    
    while True:
        raw_update = sys.stdin.buffer.read(struct_size)
        if not raw_update or len(raw_update) < struct_size:
            break
            
        event_type, side, time_ns, oid, size, price, bid, bid_vol, ask, ask_vol, position, pnl = struct.unpack(struct_format, raw_update)
        
        # Read fills: 4-byte count, then F * 25 bytes (=Bqqq)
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
        
        # Write back actions: 4-byte count, then N * 26 bytes (=Bbqqq)
        sys.stdout.buffer.write(struct.pack("=i", len(actions)))
        for action in actions:
            act_type = 1 if action["action"] == "SUBMIT" else 2 if action["action"] == "CANCEL" else 3
            direction = 1 if action["direction"] == "BUY" else -1
            sys.stdout.buffer.write(struct.pack("=Bbqqq", act_type, direction, action["order_id"], action["price"], action["size"]))
        sys.stdout.buffer.flush()

if __name__ == "__main__":
    main()
