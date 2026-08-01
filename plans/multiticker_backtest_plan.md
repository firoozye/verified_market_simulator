# Plan: Pure OCaml Multi-Ticker Cointegration Backtester

This document describes the design and implementation plan for a 100% OCaml-native multi-ticker backtester. It runs multiple market books, handles multi-feed clock synchronization, fits cointegration models, and executes tick-by-tick trading entirely within a single OCaml binary.

---

## 1. Multi-Ticker State Representation

We represent the global state of the multi-ticker simulator in OCaml using maps keyed by ticker symbols (e.g., `AAPL`, `MSFT`, `F:ER#1`). This allows tickers to be added, subtracted, or rolled dynamically without re-compiling the core structures.

```ocaml
module TickerMap = Map.Make(String)

type ticker_state = {
  book : Market_book.t;
  execution_book : Execution_book.t;
  target_corridor : Models.target_corridor; (* q_lower, q_upper, price limits *)
  position : int;
  realized_pnl : float;
  unrealized_pnl : float;
}

type global_simulator_state = {
  tickers : ticker_state TickerMap.t;
  portfolio_realized_pnl : float;
  portfolio_unrealized_pnl : float;
}
```

---

## 2. Multi-Feed Clock Synchronization (Priority Queue)

To backtest multiple tickers using separate daily `.tvms` files, the simulator must stream and merge the binary tick feeds sorted chronologically by timestamp (`time_ns`).

We implement an in-memory **Min-Heap / Priority Queue** in OCaml to merge the streams.

### Reader Interface:
Each `.tvms` reader tracks its current memory-mapped buffer offset and the next pending message:

```ocaml
type tvms_reader = {
  ticker : string;
  fd : Unix.file_descr;
  buf : (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t;
  mutable offset : int;
  mutable next_msg : Models.message option;
}
```

### The Merged Event Loop:
1. Initialize a `tvms_reader` for each active ticker and load its first message.
2. Push all readers into a priority queue sorted by `next_msg.time_ns`.
3. While the queue is not empty:
   * Pop the reader $R$ with the earliest timestamp.
   * Dispatch the message $M$ to $R$'s corresponding `Market_book.t` matching queue.
   * If a trade is executed, update the position and realized PnL for that ticker in the `global_simulator_state`.
   * Periodically update `unrealized_pnl` based on current positions and the latest mid-prices.
   * Read the next message from $R$'s file buffer, update `R.next_msg`, and push $R$ back into the priority queue.

```ocaml
module ReaderPQ = Set.Make(struct
  type t = tvms_reader
  let compare a b =
    match a.next_msg, b.next_msg with
    | None, None -> 0
    | None, _ -> 1
    | _, None -> -1
    | Some ma, Some mb -> compare ma.time_ns mb.time_ns
end)
```

---

## 3. Cointegration Strategy & Target Corridors

The slow-loop strategy runs entirely in OCaml. At each 1-minute interval (tracked by the popped message timestamps):

1. **Bar Aggregation**:
   * Collect the most recent 1-minute OHLCV bar for all active tickers from the in-memory rolling history.
2. **Parameter Fitting**:
   * Update the cointegration relation parameters (hedging beta $\beta$, mean, and spread standard deviation $\sigma$) using a fast matrix library (e.g., `Lacaml` or a lightweight OCaml linear algebra module).
3. **Corridor Updates**:
   * Calculate target inventory bounds ($q_{\text{lower}}, q_{\text{upper}}$) and price thresholds for each ticker based on the spread size.
   * Update each ticker's `target_corridor` record inside the `global_simulator_state`.
4. **Tick-by-Tick Execution**:
   * Between 1-minute updates, the fast-loop processes every incoming message.
   * It checks the updated `target_corridor` for the message's ticker and places/cancels limit orders natively within that ticker's `Execution_book.t`.

---

## 4. Dynamic Ticker Addition and Subtraction

Because ticker books and readers are stored inside map structures, modifying the set of traded tickers during a backtest run is trivial:

* **To Add a Ticker**:
  * Create a new `tvms_reader` for the ticker and map its file.
  * Initialize an empty `ticker_state` (empty `Market_book.t` and `Execution_book.t`).
  * Add the ticker state to `global_simulator_state.tickers` and insert the reader into the priority queue.
* **To Subtract a Ticker**:
  * Remove the ticker's reader from the priority queue.
  * Delete the ticker entry from `global_simulator_state.tickers` (or mark it inactive to let it flatten its position).

---

## 5. Futures Curve Trading & Roll Management

When trading futures curve spreads (e.g., buying `F:ER#1` while selling `F:ER#5`), the underlying active contracts roll on specific calendar dates. Our dynamic map architecture naturally handles this rollover:

### The Rollover Transition Event
Upon reaching a roll date (pre-defined in the contract specifications calendar):
1. **Close Old Reader**: Close the file descriptor and memory mapping for the expiring front contract (e.g., `ESH6_2026-03-02.tvms` representing `F:ER#1`).
2. **Open New Reader**: Initialize a new `tvms_reader` mapping the next contract in the queue (e.g., `ESM6_2026-03-02.tvms`).
3. **State Re-initialization**:
   * Reset the `Market_book.t` and `Execution_book.t` for the rolled ticker to empty (since limit order books do not carry over across expiries).
   * **Carry-over Position**: Convert the outstanding position $q$ to the new contract. 
   * **Price Adjustment (Roll Gap)**: To prevent artificial jumps in unrealized PnL due to the price spread between the old and new contract (the basis gap), we record the price difference at the roll boundary as a cash adjustment constant inside the ticker's realized PnL accumulator.

### Curve Allocation (`F:ER#1`, `F:ER#5`, `F:ER#9`)
Each leg of the curve is represented as a separate entry in the OCaml `TickerMap` (e.g. keying `F:ER#1`, `F:ER#5`, etc.).
* Each leg is allocated its own concurrent worker domain and priority queue entry.
* They roll independently according to their respective contract calendars, while the central coordinator domain synchronizes their allocations at the slow-loop level.

---

## 6. Implementation Roadmap

### Phase 1: Mmap Multi-Reader
Implement the `tvms_reader` and Priority Queue modules in a new coordinator file `simulator/bin/multiticker_coordinator.ml`.

### Phase 2: Cointegration Estimation Module
Write a native OCaml matrix/algebra module to compute rolling spreads, covariance, and hedge ratios.

### Phase 3: Integrated Event Loop
Assemble the unified event loop in `multiticker_coordinator.ml`, linking the priority-queue stream merger, the 1-minute bar closes, and the fast execution corridor updates.

### Phase 4: Curve Rollover Calendar
Add contract specification calendars to manage automatic file swaps on roll dates.
