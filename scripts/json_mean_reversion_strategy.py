import json
import logging
import sys

# Set up logging to stderr so it doesn't interfere with stdout JSON pipe
logging.basicConfig(
    level=logging.INFO, stream=sys.stderr, format="%(levelname)s - %(message)s"
)


class MeanReversionStrategy:
    def __init__(self):
        self.window_size = 1000
        # Lower threshold to 5 cents so it trades more frequently
        self.deviation_threshold = int(0.05 * 10000)
        self.price_history = []
        self.next_order_id = 1
        self.active_orders = {}
        self.last_log_time = 0

    def process(self, state):
        market_state = state.get("market_state", {})
        bids = market_state.get("bids", [])
        asks = market_state.get("asks", [])

        if not bids or not asks:
            return []

        best_bid = bids[0][0]
        best_ask = asks[0][0]
        mid_price = (best_bid + best_ask) // 2

        self.price_history.append(mid_price)
        if len(self.price_history) > self.window_size:
            self.price_history.pop(0)

        actions = []

        # Check fills to clean up active orders
        for fill in state.get("fills", []):
            if fill.get("is_fully_filled"):
                self.active_orders.pop(fill.get("order_id"), None)

        if len(self.price_history) < self.window_size:
            return actions

        sma = sum(self.price_history) / self.window_size

        algo_state = state.get("algo_state", {})
        position = algo_state.get("position", 0)
        pnl = algo_state.get("pnl", 0)

        # Periodic logging to track performance on stderr
        # (every 1 hour of simulation time)
        current_time = state.get("time_ns", 0)
        if current_time - self.last_log_time >= 3_600_000_000_000:
            sim_hours = current_time / 3_600_000_000_000
            logging.info(
                f"Sim Time: {sim_hours:.1f}h | PnL: {pnl / 10000:.2f} USD | "
                f"Pos: {position} | SMA: {sma / 10000:.2f} | "
                f"Mid: {mid_price / 10000:.2f}"
            )
            self.last_log_time = current_time

        # Basic deviation logic
        if mid_price < sma - self.deviation_threshold and position <= 0:
            # Undervalued: Execute aggressive buy
            size = 100  # Buy 100 shares
            actions.append(
                {
                    "action": "SUBMIT",
                    "direction": "BUY",
                    "price": best_ask,
                    "size": size,
                    "order_id": self.next_order_id,
                }
            )
            self.active_orders[self.next_order_id] = "BUY"
            self.next_order_id += 1

        elif mid_price > sma + self.deviation_threshold and position >= 0:
            # Overvalued: Execute aggressive sell
            size = 100
            actions.append(
                {
                    "action": "SUBMIT",
                    "direction": "SELL",
                    "price": best_bid,
                    "size": size,
                    "order_id": self.next_order_id,
                }
            )
            self.active_orders[self.next_order_id] = "SELL"
            self.next_order_id += 1

        return actions


def main():
    strategy = MeanReversionStrategy()
    logging.info("Starting JSON Mean Reversion Strategy Backtester")

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue

        try:
            state = json.loads(line)
        except json.JSONDecodeError:
            continue

        actions = strategy.process(state)
        # Flush stdout to ensure the simulator receives the response immediately
        print(json.dumps(actions), flush=True)


if __name__ == "__main__":
    main()
