import json
import logging
import sys
import os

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
            self.risk_aversion = 0.05  # Lower risk aversion = higher allocations
            self.max_position = 1000
        else:
            self.risk_aversion = 0.20  # Higher risk aversion = lower allocations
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
            variance = 10000.0  # Default initial variance (equivalent to 1 USD deviation squared)
            if len(self.bar_close_history) > 1:
                mean = sum(self.bar_close_history) / len(self.bar_close_history)
                variance = sum((x - mean) ** 2 for x in self.bar_close_history) / len(self.bar_close_history)
                variance = max(100.0, variance)  # Prevent divide-by-zero or tiny variance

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

            # Sizing formula: target position = -deviation / (risk_aversion * variance)
            # The negative sign is because we sell when deviation > 0 and buy when deviation < 0
            target_pos = -deviation / (self.risk_aversion * variance)
            
            # Scale up target position (convert from fraction to shares)
            # Normalise deviation and variance using typical stock parameters
            target_pos = int(target_pos * 1000)
            
            # Clip target position to the max position bounds
            target_pos = max(-self.max_position, min(self.max_position, target_pos))

            # Half-width spread filter: don't trade if deviation is smaller than half of spread
            half_width = (best_ask - best_bid) // 2
            if abs(deviation) > half_width:
                order_size = target_pos - position
                
                if order_size > 10 and position < self.max_position:
                    # Place BUY order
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
                    # Place SELL order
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
    logging.info(f"Starting EWMA Mean Reversion Strategy in {mode}-alloc mode")

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue

        try:
            state = json.loads(line)
        except json.JSONDecodeError:
            continue

        actions = strategy.process(state)
        print(json.dumps(actions), flush=True)

if __name__ == "__main__":
    main()
