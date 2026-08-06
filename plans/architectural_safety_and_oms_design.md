# VMS Architectural Safety & OMS Design Plan

This document defines the architectural guidelines to enforce a zero-mutability design in the core simulator while accommodating high-frequency order tracking and decoupled execution frequencies.

---

## 1. Zero-Mutability Design: Functional Core, Imperative Shell

To eliminate the risks and complexity of mutable state (especially in multicore environments), we structure VMS using the **Functional Core, Imperative Shell** pattern.

```
       ┌────────────────────────────────────────────────────────┐
       │             Imperative Shell (Outer Boundary)          │
       │   - Handles Network/File I/O, mmap buffers           │
       │   - Drives the loop using Tail-Recursive State-Loops   │
       └───────────────────────────┬────────────────────────────┘
                                   │ (Passes state explicitly)
                                   ▼
       ┌────────────────────────────────────────────────────────┐
       │             Functional Core (Business Logic)           │
       │   - 100% Pure, Immutable Mealy Machines                │
       │   - Matching Engine (Execution_book)                   │
       │   - Strategy Calculations & OMS Order Tracking         │
       └────────────────────────────────────────────────────────┘
```

### Tail-Recursive Loops instead of Mutable Variables
In OCaml, we can write the main simulation event loops without using any mutable reference cells (`ref` variables) by implementing them as **tail-recursive functions**. The compiler translates tail-recursive calls into clean, iterative assembly loops, yielding high performance without side-effects.

```ocaml
(* Pure, zero-mutability simulation loop *)
let rec run_simulation state offset max_offset =
  if offset >= max_offset then state
  else
    let tick = read_tick_at_offset offset in
    let (next_state, executions) = process_tick state tick in
    run_simulation next_state (offset + 34) max_offset
```

---

## 2. Decoupled OMS and Strategy Interfaces

We establish a clear boundary between the **Strategy** (mathematical forecasting and pricing) and the **OMS** (execution routing and compliance).

```
                        ┌──────────────────────────┐
                        │      Strategy Engine     │
                        │ (Calculates Alpha, Pfll) │
                        └────────────┬─────────────┘
                                     │ (Target corridor signals)
                                     ▼
                        ┌──────────────────────────┐
                        │      OMS Core (Pure)     │
                        │ (Tracks state, validates)│
                        └────────────┬─────────────┘
                                     │ (Action queue)
                                     ▼
                        ┌──────────────────────────┐
                        │     Execution Gateway    │
                        │   (Routes to Exchange)   │
                        └──────────────────────────┘
```

### 1. Strategy Engine (The Analyst)
*   **Role**: Computes mathematical parameters, fair values ($P_{\text{fair}}$), and fill probabilities ($P_{\text{fill}}$) based on queue placement.
*   **Outputs**: Outputs high-level execution targets or price corridors to the OMS. It does not track order IDs or network states.

### 2. OMS Core (The Administrator)
*   **Role**: Tracks active order states, performs the `Mm_utils.reconcile` loop, and enforces risk checks.
*   **State Representation**:
    ```ocaml
    type oms_state = {
      active_orders      : OrderMap.t; (* Immutable map of order_id -> active_order *)
      portfolio_position : int;
      realized_pnl       : int;
      config             : oms_config;
    }
    ```
*   **Purity**: Every order submission returns a new `oms_state` object. If an order fails a pre-trade risk check (e.g., trying to place an aggressive order when `allow_aggressive = false`), the OMS rejects it by returning the unchanged `oms_state` and an error report.

---

## 3. Slow-Signal / Fast-Execution State Sharing

When executing across multiple OCaml 5 `Domains`, the slow thread (generating alpha indicators) must communicate with the fast thread (managing the matching book) without introducing lock contention on mutable variables.

*   **Atomic Envelope Swapping**: The slow thread writes the updated price corridor parameters to a new immutable record. It then performs an atomic swap on a global `Atomic.t` reference.
*   **Lock-Free Reads**: On every tick, the fast-execution thread performs a low-overhead atomic read (`Atomic.get`) to retrieve the latest corridor parameters. This ensures that the hot path never blocks or waits for locks.
