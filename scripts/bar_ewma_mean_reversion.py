import json
import logging
import sys

# Set up logging to stderr so it doesn't interfere with stdout JSON pipe
logging.basicConfig(
    level=logging.INFO, stream=sys.stderr, format="%(levelname)s - %(message)s"
)

class BarEwmaMeanReversionStrategy:
    def __init__(self):
        # 1-minute bar size in nanoseconds
        self.bar_duration_ns = 60_000_000_000
        self.alpha = 0.1
        self.deviation_threshold = 200  # 2 cents (LOBSTER scaling: 10,000 = 1 USD)
        self.max_position = 500
        
        # State tracking
        self.ewma_price = None
        self.current_bar_prices = []
        self.current_bar_start_time = None
        
        self.next_order_id = 1
        self.active_orders = {}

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

        # Check if the current 1-minute bar has closed
        if time_ns >= self.current_bar_start_time + self.bar_duration_ns:
            # Calculate bar close price
            bar_close = self.current_bar_prices[-1]
            
            # Update EWMA
            if self.ewma_price is None:
                self.ewma_price = bar_close
            else:
                self.ewma_price = self.alpha * bar_close + (1 - self.alpha) * self.ewma_price
                
            # Reset bar state
            self.current_bar_prices = []
            self.current_bar_start_time = time_ns

        actions = []
        algo_state = state.get("algo_state", {})
        position = algo_state.get("position", 0)

        # Execute mean-reversion logic if we have a valid reference price
        if self.ewma_price is not None:
            deviation = mid_price - self.ewma_price
            
            if deviation < -self.deviation_threshold and position < self.max_position:
                # Undervalued: buy aggressively crossing the spread
                size = 100
                actions.append({
                    "action": "SUBMIT",
                    "direction": "BUY",
                    "price": best_ask,
                    "size": size,
                    "order_id": self.next_order_id
                })
                self.active_orders[self.next_order_id] = "BUY"
                self.next_order_id += 1
                
            elif deviation > self.deviation_threshold and position > -self.max_position:
                # Overvalued: sell aggressively crossing the spread
                size = 100
                actions.append({
                    "action": "SUBMIT",
                    "direction": "SELL",
                    "price": best_bid,
                    "size": size,
                    "order_id": self.next_order_id
                })
                self.active_orders[self.next_order_id] = "SELL"
                self.next_order_id += 1

        return actions

def main():
    strategy = BarEwmaMeanReversionStrategy()
    logging.info("Starting EWMA Mean Reversion Strategy")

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
