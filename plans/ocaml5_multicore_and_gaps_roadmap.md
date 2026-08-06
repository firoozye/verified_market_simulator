# OCaml 5 Multicore and Gap Resolution Roadmap

This roadmap outlines the plan to transition the Verified Market Simulator (VMS) to OCaml 5 Domains-based parallel backtesting and systematically address the remaining functional and verification gaps.

---

## Phase 1: OCaml 5 Domains-Based Parallel Backtester

Currently, parallel backtesting is performed externally by spawning separate OS processes (e.g., via shell scripts or `qsub`). In OCaml 5, we can execute true parallel multi-ticker backtesting in-process using native CPU domains, bypassing IPC serialization and OS scheduling latency.

```
                     ┌──────────────────────────────────┐
                     │     OCaml 5 Main Domain (0)      │
                     │  (Aggregates Portfolio Risk/PnL) │
                     └───────┬──────────────────┬───────┘
                             │                  │
            ┌────────────────┘                  └────────────────┐
            ▼                                                    ▼
┌───────────────────────┐                            ┌───────────────────────┐
│     Worker Domain 1   │                            │     Worker Domain 2   │
│  (AAPL Feed & Engine) │                            │  (NVDA Feed & Engine) │
└───────────────────────┘                            └───────────────────────┘
```

### 1. The Multi-Domain Architecture
*   **Worker Domains**: Each ticker's feed processing, matching engine book (`Execution_book`), and local quoting strategy will run inside its own spawned `Domain` (`Domain.spawn`).
*   **Shared Portfolio State**: A shared, thread-safe memory segment containing the portfolio-level realized/unrealized PnL, margin requirements, and global position limits.
*   **Synchronized Communication**:
    *   We will use lock-free queues (`Domain.Dune_local_queue` or standard atomic references) to push fill reports from worker domains to the main domain.
    *   Main Domain (0) will run a high-frequency polling loop or event-loop barrier to aggregate positions and perform global risk checks.

---

## Phase 2: Slow-Signal / Fast-Execution IPC

To handle complex predictive signals (e.g., cointegration variables or rolling regression parameters) without bottlenecking the microsecond order book matching logic, we decouple the strategy into two distinct processing loops:

```
┌─────────────────────────────────┐                 ┌─────────────────────────────────┐
│   Slow-Signal Thread/Process    │   Corridor IPC  │    Fast-Execution Event Loop    │
│  (Calculates EWMA, Drift, etc.  ├────────────────►│ (Quotes passively, monitors the │
│  Updates corridor boundaries)   │   (32-Byte)     │  pre-trade risk bounds in real) │
└─────────────────────────────────┘                 └─────────────────────────────────┘
```

### 1. The Corridor Exchange Protocol
*   The **Slow Process** calculates target inventory corridors (upper/lower bounds) at discrete intervals (e.g., 1-second or 1-minute bars).
*   It packages these bounds into a **32-byte binary protocol**:
    *   `Signal timestamp` (8 bytes)
    *   `Optimal entry price` (8 bytes)
    *   `Passive corridor width` (4 bytes)
    *   `Aggressive corrective width` (4 bytes)
    *   `Volatility/Variance indicator` (8 bytes)
*   The **Fast-Execution Loop** (which runs in-process with the matching engine) reads this 32-byte struct. It continuously quotes the book passively, adjusting bids and asks relative to the latest received target corridor without performing expensive signal recalculations.

---

## Phase 3: Dynamic Inventory Bounds & Splines

To prevent toxic adverse selection under high volatility, we will replace the static inventory bounds (which currently use fixed corridors) with dynamic thresholds.

*   **Avellaneda-Stoikov Spline Bounds (`SplineBound`)**: We will implement cubic spline interpolation to dynamically scale inventory bounds as a function of the rolling variance and execution hazard rate.
*   **Integration**: Integrate the spline solver into the quoter strategy, causing the passive quoting spread to widen automatically when inventory deviates from the spline target.

---

## Phase 4: Formal Verification Expansion (Strategy B)

We will expand the formal verification proofs to cover the OCaml strategy logic directly, rather than only verifying the matching engine AVL book.

*   **coq-of-ocaml Integration**: We will utilize the `coq-of-ocaml` compiler to translate the OCaml strategy definitions (`mean_reversion_strategy.ml`) directly into Coq.
*   **Equivalence Proofs**: Write Coq proofs demonstrating that the strategy's order submission logic preserves book safety invariants (i.e., that it can never submit an invalid price or violate the passive-only risk gate).
