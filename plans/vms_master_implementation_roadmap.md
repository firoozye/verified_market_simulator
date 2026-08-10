# VMS Master Implementation Roadmap

This master roadmap combines the OCaml 5 Domains-based parallel backtester design, the slow-signal/fast-execution decoupled loops, and the functional core/imperative shell constraints into a single, unified development plan.

---

## 1. Architectural Principles (Core Invariants)

*   **Functional Core**: The matching engine (`Execution_book`), OMS state logic (`oms_state`), and strategy execution rules are 100% pure Mealy machines. They take immutable state records and return new states.
*   **Zero-Mutability Loops**: Outer simulation loops are driven by tail-recursive state-passing functions rather than mutable `ref` variables.
*   **Lock-Free State Sharing**: Threads communicate across domain boundaries using atomic reference swapping (`Atomic.t`) to prevent lock contention and preserve low-latency execution budgets.

---

## 2. Combined Implementation Phases

### Phase 1: In-Process OCaml 5 Multi-Domain Parallel Runner [ACTIVE]
*   **Objective**: Run backtests over multiple tickers concurrently in-process using OCaml 5 CPU domains.
*   **Deliverables**:
    *   Create [simulator/bin/multiticker_parallel_runner.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/bin/multiticker_parallel_runner.ml).
    *   In the runner, spawn a `Domain` (`Domain.spawn`) for each selected ticker.
    *   Each domain executes its own pure, tail-recursive event-loop parsing `.tvms` files.
    *   Implement an atomic state aggregation structure to track global portfolio performance.

### Phase 2: Decoupled Slow-Signal / Fast-Execution & 32-Byte Corridor IPC
*   **Objective**: Separate heavy analytical signals (macro-alpha) from the tick-by-tick matching loop.
*   **Deliverables**:
    *   Define the 32-byte binary exchange struct containing target pricing corridors and volatility signals.
    *   Implement the slow-signal thread to calculate indicators at discrete intervals (e.g., 1-second bars).
    *   Implement the fast-execution loop to consume these signals via lock-free `Atomic.t` swaps and place/cancel passive quotes dynamically.

### Phase 3: Dynamic Inventory Spline Bounds
*   **Objective**: Replace static quoter thresholds with dynamic inventory bounds.
*   **Deliverables**:
    *   Implement `SplineBound` cubic interpolation inside the mathematical libraries.
    *   Scale the target inventory skew and passive spread width as a function of the rolling variance and execution hazard rate.

### Phase 4: Strategy Formal Verification
*   **Objective**: Translate the strategy logic to Coq for equivalence proving.
*   **Deliverables**:
    *   Integrate `coq-of-ocaml` to parse the OCaml strategy definitions into Coq.
    *   Prove that the order generation rules satisfy passive-only and risk-collar correctness invariants.

### Phase 5: Microstructure-driven NPV[LO] and Prob{fill} in Fast Execution
*   **Objective**: Implement real-time expected value estimation in the fast execution path using microstructure metrics.
*   **Deliverables**:
    *   Implement high-frequency feature extraction (Order Flow Imbalance, micro-price, and queue sizes) in the fast-execution loop.
    *   Develop a fast-path expected fill probability estimator ($\text{Prob}\{\text{fill}\}$) based on queue depth and flow imbalance.
    *   Compute the net present value ($NPV[LO] = \text{Prob}\{\text{fill}\} \times (\text{Limit Price} - \text{Reservation Price})$) dynamically, cancelling/replacing resting quotes when the expected value drops below a positive threshold.
