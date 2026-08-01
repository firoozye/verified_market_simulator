# Plan: Slow-Signal, Fast-Execution Architecture Migration

This document outlines the design and implementation plan to migrate the backtester to a **Slow-Signal, Fast-Execution** model. It moves order lifecycle management (submits, cancels, tracking, and latency flight-times) natively into the OCaml compiled/verified matching engine, leaving the Python strategy to act purely as a slow-loop pricing and inventory risk bounds generator.

---

## 1. Architectural Overview

```
 +----------------------------------------------------------------+
 |                           OCAML ENGINE                         |
 |  (Fast Loop - microsecond execution, order book management)    |
 +-------------------------------+--------------------------------+
                                 |
           Binary state update   |   Binary Target Corridor packet
           (ticks, position)     |   (q_lower, q_upper, price limits)
                                 v
 +-------------------------------+--------------------------------+
 |                         PYTHON STRATEGY                        |
 |  (Slow Loop - EWMA pricing, Dawson risk limits)               |
 +----------------------------------------------------------------+
```

### Responsibility Split:
*   **Python Strategy (Slow Loop)**: Runs once per bar interval (e.g., 20 seconds). It updates signals (VW-EWMA) and evaluates target inventory boundaries (via the Dawson function). It pipes a single, high-level **Target Corridor** packet to OCaml.
*   **OCaml Engine (Fast Loop)**: Evaluates incoming market ticks at microsecond speed. It automatically places, modifies, and cancels limit orders to align the actual position $q$ with the target boundaries and price limits sent by Python.

---

## 2. Protocol Redesign (Binary IPC)

We will simplify the binary communication between the processes by replacing transaction-level actions with state-level corridor targets.

### A. OCaml to Python (State Update - No Change)
OCaml will continue to pipe the 82-byte market state block at each bar close:
*   Format: `=Bbqqqqqqqqqq` (Event type, side, time_ns, order details, best bid/ask, position, PnL).
*   Fills will no longer need to be parsed by Python for position tracking, but can still be written to the trades CSV for logging.

### B. Python to OCaml (Action Update - Redesigned)
Python will no longer send individual `SUBMIT` or `CANCEL` actions. Instead, at each wakeup, Python writes a single **32-byte Target Corridor packet**:

| Offset | Type | Field | Description |
| :--- | :--- | :--- | :--- |
| **0** | `q` (int64) | `q_lower` | The lower target position boundary (BUY threshold) |
| **8** | `q` (int64) | `q_upper` | The upper target position boundary (SELL threshold) |
| **16** | `q` (int64) | `price_bid_limit` | Maximum price at which we are willing to BUY |
| **24** | `q` (int64) | `price_ask_limit` | Minimum price at which we are willing to SELL |

*   **Struct Format**: `=qqqq` (32 bytes total).

---

## 3. OCaml Fast-Loop Execution Engine

The OCaml matching engine (`algo_book.ml`) will maintain a state machine to align outstanding orders with the latest corridor bounds.

### State Tracking:
Inside `algo_book.ml`, we track:
*   `active_buy_order` : `algo_order option`
*   `active_sell_order` : `algo_order option`

### Execution Logic (Evaluated on every incoming market tick $T$):
1.  **Price Limit Checks**:
    *   If `active_buy_order` exists at price $P_{\text{buy}} > \text{price\_bid\_limit}$, trigger an immediate cancellation.
    *   If `active_sell_order` exists at price $P_{\text{sell}} < \text{price\_ask\_limit}$, trigger an immediate cancellation.
2.  **Spread-Drift Checks**:
    *   If the market spread has shifted such that our outstanding order price is too far from the best bid/ask (e.g. $> 3$ cents), cancel it to prevent stale fills.
3.  **Position Boundary Alignment**:
    *   **Under-exposed ($q < q_{\text{lower}}$)**:
        *   If no `active_buy_order` is on the book, place a BUY limit order at the best bid for size $q_{\text{lower}} - q$ (subject to max order size).
    *   **Over-exposed ($q > q_{\text{upper}}$)**:
        *   If no `active_sell_order` is on the book, place a SELL limit order at the best ask for size $q - q_{\text{upper}}$ (subject to max order size).
4.  **Instant Position Adjustments**:
    *   Fills are processed inside the OCaml matching engine. The position $q$ updates immediately, preventing duplicate order placements without any latency round-trips.

---

## 4. Implementation Phases

### Phase 1: OCaml Engine Redesign
1.  Modify `simulator/lib/models.ml` to define the target corridor record type.
2.  Update `simulator/lib/algo_book.ml` to track active buy/sell orders and implement the target corridor state machine.
3.  Update the action parsing in `simulator/bin/main.ml` to read the 32-byte `=qqqq` target corridor packet instead of the variable-length actions array.

### Phase 2: Python Strategy Simplification
1.  Remove order tracking, fill parsing, and stale order cancellation logic from `scripts/bar_ewma_mean_reversion.py`.
2.  Simplify `process()` to output only the tuple: `(q_lower, q_upper, price_bid_limit, price_ask_limit)`.
3.  Package and serialize this tuple into the 32-byte binary struct and write to `stdout`.

### Phase 3: Verification & Benchmarking
1.  Recompile using `dune build`.
2.  Execute the backtest on the AAPL dataset.
3.  Compare the results to verify that position limits are strictly respected (max position $\le 150$) and drawdowns are minimized.

---

## 5. Optional Dual-Execution Modes (Command-Line Toggle)

To maintain complete backward compatibility and support custom Python strategies that require full, transaction-level control (e.g. implementing custom iceberg orders, pegged orders, or volume-matching algorithms), the simulator will support **both** modes optionally.

### Command-Line Integration
A new command-line flag `-execution-mode` will be added to the OCaml coordinator and main executable:
```bash
opam exec -- dune exec coordinator -- -execution-mode native   # OCaml manages orders
opam exec -- dune exec coordinator -- -execution-mode python   # Python manages orders (Default)
```

### Protocol Handling:
*   **`-execution-mode python`**:
    *   OCaml parses the variable-length transaction actions structure (`SUBMIT`, `CANCEL`, `DELETE`) sent by Python as it does currently.
    *   This preserves full backward compatibility for existing scripts.
*   **`-execution-mode native`**:
    *   OCaml expects and parses the fixed-width 32-byte target corridor packet (`=qqqq`) sent by Python.
    *   The OCaml state machine manages the order lifecycles natively.


## 6. Multi-Core Concurrency with OCaml 5 Domains

To maximize backtesting throughput, we leverage OCaml 5's native multi-core support (`Domain` module) to process multiple tickers concurrently across independent CPU cores.

```
                      +------------------------------------------+
                      |         COORDINATOR DOMAIN (Main)        |
                      |  (Bar synchronization, fits cointegration|
                      |   model, writes atomic target corridors) |
                      +----+--------------------------------+----+
                           |                                |
        Read 1m bars /     | Atomic Writes:                 | Read 1m bars /
        Barrier Sync       | Target Corridor                | Barrier Sync
                           v                                v
            +--------------+-------------+   +--------------+-------------+
            |    AAPL WORKER DOMAIN      |   |    MSFT WORKER DOMAIN      |
            |  (Mmaps AAPL.tvms, CPU 1)  |   |  (Mmaps MSFT.tvms, CPU 2)  |
            +----------------------------+   +----------------------------+
```

### Parallel Worker Domains
*   We spawn a dedicated native OCaml Domain for each ticker (e.g., `Domain.spawn` for AAPL, another for MSFT). 
*   Each domain memory-maps its own `.tvms` binary file and runs the matching engine at maximum speed on its own CPU core.
*   Because each matching engine operates purely functionally on its own local `Market_book.t` and `Execution_book.t` states, there is **zero memory contention or lock overhead** between the threads.

### Lock-Step Barrier Synchronization (Backtest Mode)
In live trading, threads process ticks asynchronously as they arrive. In backtesting, however, we must keep the historical timelines aligned so that the 1-minute bar closes are synchronized across all tickers.
*   Each worker domain runs its tick-matching loop independently at maximum speed until its clock hits the next 1-minute boundary (e.g., $t = 1\text{m}$).
*   Upon hitting the boundary, the worker domain registers its completed bar and waits on a thread-safe barrier (`Domainslib.Barrier` or an atomic counter).
*   Once all active tickers reach the barrier, the coordinator thread is released to fit the cointegration model, write the new target corridors to the atomic variables, and reset the barrier.
*   The worker domains read the updated parameters and continue processing the next simulated minute.

---

## 7. Verification Aspects of the Multi-Core Coordinator

While the single-ticker matching engines are formally verified in Coq, running them concurrently introduces new concurrency-related safety and liveness questions. We break down the verification challenges and strategies:

### A. Memory Safety and Data Races (Fully Guaranteed)
In multi-threaded C or OCaml code with mutable structures, data races can corrupt data on the heap. However, because our OCaml matching engine and book representation are **purely functional and immutable**, the state update is simply a local reference binding (`state := process_message !state`). 
*   Since worker domains never read or write to other domains' book states, data race corruption on the limit order books is **algebraically impossible**.
*   The only shared variables are the atomic target corridors and the barrier counter, which are protected by OCaml's CPU-level atomic instruction mapping.

### B. Invariant Verification: Time Consistency
We must prove that the worker domains never execute trades using stale or future model parameters. 
*   **Temporal Invariant**: For any tick processed at historical time $t_{\text{tick}}$, the target corridor parameters used by the engine must have been generated by the model estimation at epoch $E = \lfloor t_{\text{tick}} / 1\text{m} \rfloor$.
*   We can formally prove this time-consistency invariant by modeling the worker and coordinator domains as interleaving state transition systems in Coq and showing that the barrier protocol prevents any worker from advancing to epoch $E + 1$ before the coordinator has completed the writes for epoch $E$.

### C. Liveness Verification: Deadlock Freedom
In multi-core execution, a common failure mode is deadlock (e.g., a worker thread terminates due to End-Of-File, leaving the remaining workers blocked on the barrier forever).
*   **Liveness Invariant**: If any active worker domain remains unblocked, the barrier protocol must guarantee progress or termination.
*   We verify this by structuring the barrier registration to handle worker EOF events, decreasing the active participant count atomically when a feed terminates.

---

## 8. Transitioning to Live Exchange Feeds

A major benefit of this OCaml-native design is the ease of transitioning from historical backtesting to live execution on physical exchanges.

```
    [ Backtest Mode ]                            [ Live Exchange Mode ]
  
   +-----------------+                          +----------------------+
   |  tvms_reader    |                          |  Live Socket Reader  |
   | (Mmapped files) |                          | (TCP/UDP Multicast)  |
   +--------+--------+                          +----------+-----------+
            |                                              |
            v                                              v
  +---------+----------------------------------------------+---------+
  |              VERIFIED OCAML MATCHING ENGINE STATE                |
  |  Processes abstract messages: Submit, Cancel, Execute, etc.      |
  +------------------------------------------------------------------+
```

To run live:
1.  **Replace the Reader Interface**: We swap out the `tvms_reader` (which reads from memory-mapped files) with a socket listener (e.g., a TCP connection or UDP multicast socket receiving live Nasdaq ITCH or Databento feeds).
2.  **Zero Engine Modifications**: Because the verified matching engine receives abstract `message` records (e.g. `Submit`, `Cancel`, `Execute`) and does not know the underlying physical source of the data, the matching logic is 100% identical.
3.  **Disable the Barrier**: In live mode, we disable the lock-step barrier. Workers process incoming ticks instantly as they arrive from the exchange socket. The coordinator thread runs its model updates on a real-world wall-clock timer (e.g. waking up every 60 seconds of system time via `Lwt_unix.sleep` or a native thread timer) to push new target corridors.
