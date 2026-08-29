# Architectural Specification: Verified Market Simulator (University Edition)

The **Verified Market Simulator (VMS) - University Edition** is a high-performance, multicore-ready, formally verified trading simulation framework designed for research and education. It provides a platform to test and mathematically prove the safety properties of algorithmic execution strategies.

This document describes the structural components, data flow, and formal verification boundaries of the University Edition.

---

## 1. Core Design Philosophy: Decoupled Verification

The primary challenge of verifying low-latency financial systems is that high-performance code is typically stateful and asynchronous, making it mathematically untreatable. VMS resolves this by separating stateful simulation infrastructure from pure business logic:
* **The Imperative Shell**: Handles high-density file I/O (LOBSTER csv loaders), operating system thread spawning, and disk-based telemetry recording.
* **The Functional Core**: Implements the Limit Order Book (LOB) matching rules, strategy quote calculations, and pre-trade risk checks. These modules are written as pure functions (Mealy machines) that map immutable state records to new state records, making them compatible with interactive theorem provers.

---

## 2. Component Architecture

The University Edition of VMS is composed of five primary modules:

```mermaid
graph TD
    subgraph Imperative Shell (CPU Domains)
        A[CSV Feed Loader] -->|Tick Events| B[L3 Feed Parser]
        B -->|Order Events| C[Trader Aggregator]
        H[Slow Loop Coordinator] -->|Atomic Skews| G[Strategy Functor]
    end

    subgraph Functional Core (Verified Boundary)
        C -->|Netted Orders| E[Pre-Trade Risk Gate]
        E -->|Compliance Check| F[Rocq Safety Proofs]
        G -->|Target Quotes| C
    end

    subgraph Asynchronous Output
        E -->|Approved Orders| I[Matching Engine]
        I -->|Fills| J[Lock-Free Atomic Corridor]
        J -->|Telemetry Logs| K[Asynchronous Recorder]
    end
    
    style F fill:#f9f,stroke:#333,stroke-width:2px
```

### 2.1 Multicore Parallel Simulation Engine (`decoupled_multicore_runner.ml`)
* **Role**: Orchestrates concurrent backtesting across multiple symbols.
* **Implementation**: Spawns isolated OCaml 5 CPU domains (`Domain.t`) for each ticker. To prevent thread locks on the hot matching path, telemetry and slow pricing signals are communicated across domain boundaries asynchronously using lock-free atomic references (`Atomic.t`).

### 2.2 Limit Order Book (LOB) State Reconstruction (`market_book.ml`)
* **Role**: Decodes high-density market feeds and maintains the Limit Order Book in real-time.
* **Implementation**: Tracks bid and ask price levels and maintains queue priority order. The data structures are optimized to minimize garbage collection (GC) allocation pauses.
* **Formal Verification**: The book’s structural properties (such as price-level sortedness and bid-ask non-crossing) are formalized in `Market_book_proofs.v`.

### 2.3 Pluggable Strategy Functors (`mean_reversion_strategy.ml`)
* **Role**: Computes theoretical quotes based on market data signals.
* **Implementation**: Parameterized over the abstract `Order_book.S` signature. This allows the strategy to run transparently on either Level 3 (order-by-order queue) or Level 2 (aggregated price depth) books.
* **Modularity**: Support for stop-loss and safety logic is designed as pluggable decorator functions that wrap the core strategy, keeping the base strategy code clean and reusable.

### 2.4 Pre-Trade Risk Firewall (`risk_gate.ml`)
* **Role**: Enforces deterministic pre-trade compliance checks (maximum position size and crossed-book fat-finger rejections) in $O(1)$ time before orders hit the exchange.
* **Implementation**: A pure function that returns the modified order size (reducing it to zero if a limit is breached).

### 2.5 Formal Verification Module (`SafetyProofs.v`)
* **Role**: Provides mathematical proofs of system safety.
* **Implementation**: Written in Rocq (Coq). It proves the inductive safety theorem `check_order_size_bounds_safe`. This guarantees that regardless of corrupt upstream inputs, floating-point strategy overflows, or logic bugs, the Risk Gate structurally prevents the trader's position from exceeding the maximum limit.

### 2.6 Microstructure Simulation & Visualization Suite (`microstructure_viz.ml`)
* **Role**: Allows researchers and students to simulate synthetic order flow, analyze book dynamics, and visualize real-time queue states.
* **Implementation**:
  * **Agent-Based Simulation**: Provides a lightweight simulation harness where students can configure synthetic agents (e.g., market makers, noise traders, informed traders) to generate L3 order events.
  * **Microstructure Metrics**: Tracks real-time indicators like Order Flow Imbalance (OFI), Volume-Synchronized Probability of Toxicity (VPIN), and queue depletion rates.
  * **Visualization Bridge**: Exports structured JSON snapshots of the LOB depth and order queues, which are rendered in Jupyter Notebooks or interactive web dashboards to plot depth profiles, spread timelines, and execution slippage.

---

## 3. Data and Execution Flow

1. **Ingestion**: The CSV feed loader reads LOBSTER data and passes tick updates to the L3 parser.
2. **Reconstruction**: The book handler updates the active book state.
3. **Quoting**: The strategy functor reads the book and current position to compute target bids and asks.
4. **Netting**: The Trader Aggregator nets the quotes and target positions.
5. **Firewall**: The netted order is verified by the Risk Gate. If approved, it is routed to the matching engine.
6. **Telemetry**: Fills and execution metrics are passed across CPU domains via atomic memory registers to be recorded asynchronously on disk.

---

## 4. Academic and Educational Applications

The University Edition serves as an open research platform for several quantitative finance and formal methods topics:
* **Algorithmic Correctness**: Proving that strategy execution logic is free of race conditions and deadlock states.
* **Custom Stop-Loss Design**: Researching and implementing new fast-local stop-loss metrics (e.g. price-std-dev circuit breakers) and slow-global portfolio stop-losses without breaking core simulator correctness.
* **Latency Engineering**: Profiling the impact of zero-allocation structures, Flambda 2 compilation, and thread pinning on execution speed.
* **Fill Heuristics**: Implementing and evaluating different probability-of-fill models (such as queue-based priority estimators vs. aggregate depth estimators) across L2 and L3 feed limits.
* **Microstructure Exploration**: Studying order-flow toxicity, estimating price impact of large executions, and visualizing real-time order queue dynamics under synthetic or historical LOBSTER feeds.
