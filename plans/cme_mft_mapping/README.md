# Architectural Mapping: CME Mid-Frequency Trading (MFT) vs. VMS Codebase

This document maps the CME MFT architectural requirements (extracted from the screenshots) directly to the specific files, structures, and proofs in the **Verified Market Simulator (VMS)** codebase.

---

## 1. Market Data Handler (MDP 3.0)
* **CME MFT Requirement**: Decodes CME UDP multicast feeds using Simple Binary Encoding (SBE) and reconstructs the Limit Order Book (LOB) in real-time, utilizing pre-allocated, array-based structures to guarantee zero-allocation memory management.
* **VMS Codebase Mapping**:
  * [market_book.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/market_book.ml): Contains the core logic for order book state representation and feed updates.
  * [algo_book.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/algo_book.ml): Reconstructs and tracks individual order queues and queue positions in real-time.
  * [Market_book_proofs.v](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/proofs/Market_book_proofs.v): Formally verifies that real-time book updates preserve structural correctness invariants under high-density message feeds.

---

## 2. Signal Engine (Proprietary Strategy)
* **CME MFT Requirement**: Computes short-term fair value, queue position dynamics, and order imbalance metrics. It must be functionally pure, consuming the LOB state and inventory updates to generate unconstrained theoretical orders.
* **VMS Codebase Mapping**:
  * [mean_reversion_strategy.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/mean_reversion_strategy.ml): Implements the signal engine. It calculates price variance, spread half-width, and short-term mid-prices in a purely functional loop.
  * [mean_reversion_strategy.mli](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/mean_reversion_strategy.mli): Defines a side-effect-free, purely functional interface for signal generation.

---

## 3. Inventory & State Manager
* **CME MFT Requirement**: Tracks net open positions, filled quantities, and outstanding working limit orders (LOs). It calculates inventory skew to feed a penalty factor back to the Signal Engine to shade bids lower and price asks more aggressively.
* **VMS Codebase Mapping**:
  * [mean_reversion_strategy.ml (Lines 210–240)](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/mean_reversion_strategy.ml#L210-L240): Implements the Avellaneda-Stoikov inventory penalty model. It calculates the reservation price penalty as a function of the current net position and variance, adjusting the output quote spread dynamically.
  * [execution_book.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/execution_book.ml): Tracks filled quantities and net inventory changes.

---

## 4. Pre-Trade Risk Gateway
* **CME MFT Requirement**: Enforces deterministic business and compliance logic before any packet hits the wire. Conducts strictly bounded, $O(1)$ checks for fat-finger price bands and maximum position constraints.
* **VMS Codebase Mapping**:
  * [risk_gate.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/vms-core-subset/lib/risk_gate.ml): Implements the maximum position firewall function (`check_order_size`) bounding new orders by `max_position`.
  * [SafetyProofs.v](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/vms-core-subset/proof/SafetyProofs.v): Formal Rocq proof confirming that the risk gate structurally prevents inventory boundary violations under all possible integer parameters.

---

## 5. Order Routing & Execution Engine (iLink 3)
* **CME MFT Requirement**: The execution boundary facing the exchange. Manages the TCP session directly to a CME Market Segment Gateway (MSGW), translates intent into binary iLink 3 messages, and manages the order lifecycle finite state machine.
* **VMS Codebase Mapping**:
  * [execution_gateway.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/execution_gateway.ml): Manages simulated gateway state transitions and session limits.
  * Beamer Presentation (Slide 6) [retail_presentation.tex (Lines 119–193)](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/retail_presentation.tex#L119-L193): The TikZ diagram maps the decoupled strategy-to-routing lifecycle, isolating the unified gateway wrapper from proprietary strategy logic.

---

## 6. Asynchronous Telemetry
* **CME MFT Requirement**: Provides a regulatory audit trail and TCA data. Utilizes lock-free ring buffers to pull state changes off the execution threads, persisting data to disk asynchronously without blocking the hot path.
* **VMS Codebase Mapping**:
  * [corridor_protocol.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/corridor_protocol.ml): Packs state telemetry data.
  * [decoupled_multicore_runner.ml (Lines 90–125)](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/bin/decoupled_multicore_runner.ml#L90-L125): Utilizes OCaml 5 lock-free `Atomic` mailboxes to handle telemetry and slow signal updates across separate CPU domains, preventing locks on the matching thread.
  * [backtest_recorder.ml](file:///home/firoozye/cluster_storage_active/dev/verified_market_simulator/simulator/lib/backtest_recorder.ml): Handles asynchronous CSV recording.
