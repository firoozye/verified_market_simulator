# LOBSTER Data & Execution Engine Invariants

**Domain**: Historical Market Simulation & Order Book Matching

This rule defines strict invariants for parsing and executing historical LOBSTER/ITCH data against algorithmic trading strategies. These invariants must be maintained to prevent ghost volume corruption and accurately simulate queue spillover.

## 1. Hidden Executions (`EXECUTE_HIDDEN`)
Hidden executions represent aggressive market volume hitting passive **invisible** liquidity.
- They must **never** decrement the historical visible market liquidity.
- In `MarketOrderBook`, `EXECUTE_HIDDEN` events must strictly bypass `_get_target_order_details()` to ensure they do not accidentally fall back to matching anonymous `-price` visible snapshot blocks.

## 2. JIT Spillover Math (Algorithm Passive Fills)
To allow an algorithm to accurately capture volume from hidden executions (since visible orders have priority over hidden ones), the simulator generates Just-In-Time (JIT) queue deltas.
- Set the `start_queue_position` of the hidden execution to the **total visible size of the queue** (e.g. `total_visible_size = visible_level[0] if visible_level else 0`).
- This forces the historical execution volume to correctly sweep *behind* visible market shares, filling any algorithmic orders resting behind the market without corrupting the historical book.

## 3. Queue Position Clamping
When tracking `queue_position` changes during an execution, we must prevent algorithmic orders from negatively overflowing past the start boundary of the execution if the volume only partially overlaps.
- Always apply `max(delta.start_queue_position, order.queue_position + delta.delta)` when updating `queue_position`.
