# Execution Engine Mechanics

This document outlines the current state and architecture of the matching engine in the verified market simulator. It serves as a reference for integrating these components into the main event loop and writing tests.

## Core Philosophy: Zero Market Impact (ZMI)
The simulator is designed with a strict **Zero Market Impact** constraint. The algorithm interacts as a "ghost" in the historical environment. 
- The central historical `MarketOrderBook` must perfectly reconstruct the LOBSTER historical state.
- The algorithm's actions cannot mutate the path of the historical book.
- The algorithm receives realistic fill feedback (partial and full fills) based strictly on historical queue priority and available liquidity.

## The Two-Phase Execution Book
The `ExecutionBook` acts as the coordinator and exchange router. It maintains three states:
1. `market_order_book`: The pure historical state.
2. `algo_order_book`: The state of the algorithm's resting (passive) limit orders.
3. `consumed_order_volume`: A dictionary tracking how much of specific historical orders the algorithm has aggressively "eaten", preventing double-dipping.

### 1. Active / Aggressive Matching ("Ghost Executions")
When the algorithm submits an order (`ExecutionBook.process_new_algo_message`), it acts as the aggressor.
- The engine checks if the incoming algorithm order crosses the spread of the historical `MarketOrderBook`.
- If it does, the algorithm order consumes resting historical liquidity.
- **Double-dip Prevention**: The engine increments `consumed_order_volume` for the matched historical order IDs. The historical LOBSTER order itself is *not* removed from the `MarketOrderBook`.
- **Fills**: Generates `ExecutedOrderReport` with `PARTIALLY_FILLED` or `FILLED` states.
- **Remainder**: Any unfilled quantity of the algorithm's order is pushed into the `AlgoOrderBook` as a passive resting limit order at the back of the current queue.

### 2. Passive Matching (Queue Position Tracking)
When a historical LOBSTER message arrives (`ExecutionBook.process_new_market_message`), the historical market acts as the aggressor.
- An incoming `EXECUTE_VISIBLE` means a historical market order matched against resting liquidity.
- The `MarketOrderBook` calculates exactly *where* in the queue the execution happened (`QueuePositionDelta`).
- The `AlgoOrderBook.match_with_market_execution` compares this historical execution against the algorithm's resting orders at that exact price.
- **The Overlap**: If the historical execution reaches the algorithm's `queue_position`, the algorithm's order is filled (partially or fully) by the overlapping volume.
- **Queue Advancement**: After matching, all algorithm orders behind the historical execution slide forward in the queue, getting closer to execution.

## The Initial Snapshot Context ("Anonymous Blocks")
**The Problem**: LOBSTER snapshots provide `[Price, Volume]` layers but do not provide the granular `OrderID` composition of that volume. 

**The Solution**: "Anonymous Blocks"
- During initialization, the initial snapshot volume at each price level will be injected into the `MarketOrderBook` as a single massive order.
- To identify it, it will use a reserved ID convention (e.g., `-Price`).
- Because it existed before the simulation started, it sits at the absolute front of the queue (`queue_position = 0`).
- When historical `CANCEL`, `DELETE`, or `EXECUTE` messages arrive for `OrderID`s the simulator doesn't recognize, they are safely routed to subtract volume from these initial anonymous blocks.
- **Integration Note**: This still needs to be fully wired up in the stream consumer/initialization phase.

## Next Integration Steps
1. **Initial Book Setup**: Update `Streamer` or `Market` initialization to parse the first order book file line and populate the `MarketOrderBook` with anonymous blocks.
2. **Main Event Loop** (`simulator.py`): Wire up the `while is_running()` loop to:
    - Pass LOBSTER messages to `ExecutionBook.process_new_market_message()`.
    - Catch the resulting `tuple[ExecutionBook, fills]`.
    - Route those fills back to the Algorithm's feedback hooks.
    - Check the Algorithm for new messages and route them to `ExecutionBook.process_new_algo_message()`.
3. **Testing**: Write deterministic unit tests ensuring partial fills trigger exactly when queue positions overlap.
