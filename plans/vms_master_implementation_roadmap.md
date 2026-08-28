# VMS Master Implementation Roadmap: High-Performance, Verified Trading

This master roadmap coordinates the L2/L3 feed split, the fill probability model, the escalating stop-loss middleware, and the zero-allocation performance optimizations into a single, unified development plan. It establishes the boundary between public (open-source) core components and proprietary (closed-source) trading intellectual property (IP).

---

## 1. Release Strategy: Public vs. Private Components

To maximize the impact of the public code release while preserving proprietary trading advantages, the codebase is split as follows:

| Component | Public Core (`vms-core-subset`) | Proprietary Core (Closed-Source) | Rationale |
| :--- | :--- | :--- | :--- |
| **Pre-Trade Risk Gate** | Complete (`risk_gate.ml` / `SafetyProofs.v`) | None | Publicly demonstrates mathematical safety. |
| **OCaml 5 Multicore** | Parallel domain runner and lock-free atomic mailboxes | Multi-asset execution wrappers | Showcases OCaml 5 parallel scaling. |
| **Order Book Module** | `Order_book.S` interface and L3 queue tracker | Specialized L3 priority estimators | Interface is generic; analytics are proprietary. |
| **L2 Book Optimization** | Circular array-based L2 book representation | None | Demonstrates cache-friendly design. |
| **CPU Pinning** | Thread affinity C bindings | None | Standard systems optimization, not trading IP. |
| **Trader Aggregator** | Generic `Trader` module netting strategy targets | None | Showcases modular execution pipelines; strategies remain closed-source. |
| **Stop-Loss Engine** | Pluggable decorator interface & local stop-loss | Portfolio covariance stop-loss | Logic structure is generic; covariance math is IP. |
| **Fill Probability** | Generic signature & simple linear model | Non-linear models & fitting weights | Analytics and calibration are proprietary. |
| **Toxicity Filters** | Interface definition | Real-time alpha indicators | Protects proprietary signal logic. |

---

## 2. Phased Development Roadmap

### Phase 1: Local Modeling (L3 First, Private Repository)
* **Objective**: Develop the core mathematical models (fill probability and local stop-loss) on the existing L3 book to maintain high development and research velocity.
* **Deliverables**:
  * Develop the L3 `prob(fill)` model based on active queue position (e.g. tracking how many shares are resting ahead of our order) and local Order Flow Imbalance (OFI).
  * Implement the pluggable stop-loss middleware decorator.
  * Implement the fast-local escalation triggers: Magnitude (price gap crosses a high limit) and Persistence (price gap remains elevated over a reset line for a duration, debounced via hysteresis).
  * Integrate these features into the L3 backtester. Keep all data structures functional and simple to avoid debugging rigid memory layouts.

### Phase 2: L2/L3 Abstraction & Portfolio Coordination (Private & Public)
* **Objective**: Decouple the strategy engine from the feed level and implement cross-asset portfolio risk stop-losses.
* **Deliverables**:
  * Define the unified `Order_book.S` signature to expose the common query functions (including the abstract `estimate_fill_probability` and `toxicity_indicator` functions).
  * Implement the `L2Book` aggregate backend, coding the L2 fill probability heuristic using order flow imbalance.
  * Refactor `Mean_reversion_strategy` into a functor parameterized by `Order_book.S`.
  * Implement the unified `Trader` aggregator to net strategy positions and merge quote ladders across all active models on a single ticker.
  * Implement the slow-loop Portfolio Risk Coordinator. Every bar, it gathers positions via lock-free atomic references, updates its portfolio covariance matrix, and broadcasts systemic or residual correlation-break signals.
  * Verify the abstract strategy position bounds in Rocq.

### Phase 3: High-Performance Zero-Allocation Push (Private & Public)
* **Objective**: Optimize the stable modules for sub-microsecond latency.
* **Deliverables**:
  * Convert the fast-path order book queries and pricing loops to fixed-point integers, removing boxed float allocations.
  * Implement the circular price-level array representation inside the L2 book module to maximize cache locality.
  * Add the C bindings to pin each domain to a dedicated physical CPU core during thread initialization.

### Phase 4: Public Release Extraction
* **Objective**: Package the non-proprietary optimized core into the public repository.
* **Deliverables**:
  * Copy the verified risk gate, the abstract order book signature, the circular L2 book representation, the generic parallel domain runner, the local stop-loss decorator, the `Trader` aggregator, and the CPU affinity bindings into `vms-core-subset/`.
  * Ensure the public project compiles and checks its proofs cleanly with a single command.
