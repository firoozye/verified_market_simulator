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

### Phase 1: Local Modeling & Decoupled Execution (Completed)
* **Objective**: Develop the core mathematical models (fill probability, local stop-loss, and toxicity) and establish a clean separation of concerns.
* **Deliverables**:
  * Extracted the order placement math, OFI toxicity checks, stop-loss state machines, and optimal execution trajectory slicers into a generic `Fast_quoter` module.
  * Restructured the `Mean_reversion_strategy` to calculate pure slow alpha signals (fair value reference price and rolling volatility) at the bar close.
  * Implemented polymorphic execution policies (`AvellanedaStoikov`, `CarteaJaimungal`, `AlmgrenChriss`, `Twap`, and `Vwap`) to allow the slow loop to dynamically dictate execution targets and methods via the shared Atomic Corridor.
  * Verified that the unified backtester compiles and all unit tests pass cleanly.

### Phase 2: L2/L3 Feed Abstraction & Portfolio Coordination (Completed)
* **Objective**: Decouple the strategy engine from the feed level and implement cross-asset portfolio risk stop-losses.
* **Deliverables**:
  * Defined the unified `Order_book.S` signature to expose price, volume, and abstract toxicity/fill probability estimation functions across L2 and L3.
  * Implemented `L2Book` aggregate depth backend reconstruction and `L3Book` queue tracking.
  * Refactored the strategies and fast quoter to be functors parameterized by `Order_book.S`.
  * Implemented the unified `Trader` aggregator to net strategy positions and perform wash netting across quote ladders on a single ticker.
  * Implemented the slow-loop Portfolio Risk Coordinator using Exponentially Weighted Moving Covariance (EWMC) in O(1) space to broadcast systemic and residual risk directives.
  * Created `corridor_protocol.py` Python Enum helper and binary struct packaging module.
  * Added a workable `ProprietaryModel` pegging stub inside the compiled fast execution path.
  * Verified strategy position safety bounds inductively in Rocq/Coq.

### Phase 3: High-Performance Zero-Allocation Push (Completed)
* **Objective**: Optimize the stable modules for sub-microsecond latency.
* **Deliverables**:
  * Leveraged fixed-point integer pricing throughout all order books, avoiding float allocations on the matching critical path.
  * Implemented `L2FlatBook` using flat, pre-allocated memory arrays that shift dynamically to align with inside market prices, maximizing CPU cache locality.
  * Integrated native C FFI affinity bindings to pin the high-frequency backtester thread and slow-loop calculation domains to dedicated physical CPU cores.

### Phase 4: Public Release Extraction
* **Objective**: Package the non-proprietary optimized core into the public repository.
* **Deliverables**:
  * Copy the verified risk gate, the abstract order book signature, the circular L2 book representation, the generic parallel domain runner, the local stop-loss decorator, the `Trader` aggregator, and the CPU affinity bindings into `vms-core-subset/`.
  * Ensure the public project compiles and checks its proofs cleanly with a single command.

---

## 3. Possible Enhancements

The following features were discussed and deferred for later execution:
* **Formally Verified Stop-Loss and Toxicity Rules**: Write Rocq/Coq inductive proofs for the stop-loss state machine and toxicity filters (e.g. proving that a strategy under defense or toxicity constraints is mathematically guaranteed never to submit increasing orders).
* **Parallelogram Corridors for Mean-Reverting Strategies**: Shift target inventory dynamically based on the price divergence between the live mid-price and the fair value reference, skewing quoting bands to accumulate or de-accumulate exposure dynamically.
* **Sophisticated Book-Walking Fill Heuristics (L2/L3)**: Replace basic distance-decay heuristics with book-walking models. In Level 2, calculate fill probabilities by accumulating volume barriers up to the target price relative to historical trade size rates. In Level 3, walk order queues to estimate fills based on local queue depletion rates and cancellation speeds.
* Visualizations in dashboard. Following grafana_visualizations.md and micro_models_and_visualizations.md, implement a dashboard to visualize the L2/L3 book, toxicity, and fill probability models in real-time. Visualize the
  LOB, and show it as a movie.
