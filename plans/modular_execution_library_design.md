# Architectural Design: Modular Execution Libraries for VMS

This document outlines the design for segregating trading strategies, order book simulation, and order routing/execution utilities within the Verified Market Simulator (VMS) framework. This modular architecture allows the core formally verified matching engine to remain completely generic while providing extension libraries tailored for different trading styles.

---

## 1. Modular Architecture Overview

The system is split into three decoupled layers. This separation ensures that the verified simulator core remains independent of strategy-specific heuristics or private connectivity protocols.

```
                  +-----------------------------------------+
                  |            Trading Strategy             |
                  |     (Python / OCaml / C++ Strategy)     |  <-- Implemented in OCaml, C++, or Python
                  +-----------------------------------------+
                                 /            \
                                /              \  (Imports / IPC / FFI)
                               v                v
                 +-------------------+    +-----------------------------+
                 |  VMS Core API     |    |  Execution Utility Library  |
                 |  (Extracted LOB)  |    |  (OCaml compiled binaries)  |
                 +-------------------+    +-----------------------------+
```

1.  **VMS Core API**: The purely functional, formally verified order book matching engine (implemented in Coq and compiled as OCaml native binaries). It receives standard event structures (Submit, Cancel) and outputs L2/L3 states and executions.
2.  **Execution Utility Library**: A suite of unverified helper libraries (compiled in OCaml) that strategies can optionally import to translate abstract signals into physical exchange order sequences.
3.  **Trading Strategy**: The top-level controller that receives market feeds, computes mathematical alpha signals, and uses the execution libraries to route orders. Strategies can be written natively in OCaml, in C++ (via IPC/FFI), or in Python (via IPC/JSON) depending on performance and development needs.

---

## 2. Library Variants: Decoupling Market Making from Directional Execution

Different algorithmic trading styles require vastly different execution logic. We separate these utilities into three distinct library modules:

```
                            +--------------------------+
                            | Execution Utility Libs   |
                            +--------------------------+
                            /            |             \
                           /             |              \
                          v              v               v
                +------------+    +------------+    +------------+
                |  mm_utils  |    | exec_utils |    | prod_utils |
                |  (Passive) |    |  (Active)  |    | (Private)  |
                +------------+    +------------+    +------------+
```

### A. Market Making Utilities (`mm_utils` / `mm_pub_utils`)
Designed for passive liquidity provision strategies. These utilities focus on spread capture, queue placement, and order book pressure.
*   **Simple Quoting Offset**: Computes passive bid and ask price levels based on a reference mid-price and spread half-width ($R \pm \Delta$).
*   **Basic Order Reconciler (Queue Diffing)**: Compares desired quote levels to active resting orders and outputs the minimal set of modification or cancellation commands to reduce socket/pipe bandwidth.
*   **Spread Volatility Stop**: Prevents placing passive quotes when the bid-ask spread widens past a user-defined threshold, protecting against liquidity holes.

### B. Optimal Execution Utilities (`exec_utils` / `exec_pub_utils`)
Designed for directional or statistical arbitrage strategies that execute large trade blocks (parent orders) using active/taker execution.
*   **Optimal Trajectory Controller (Almgren-Chriss)**: Implements the Almgren-Chriss (2000) framework. It calculates the optimal liquidation path over a finite time horizon, balancing market impact (trading faster) against inventory risk/variance (trading slower).
*   **Slicing Engines (TWAP / VWAP)**: Slices large parent orders into time-weighted (TWAP) or volume-weighted (VWAP) child order trajectories based on historical volume curves.
*   **Passive-Taker router**: Automatically decides whether to post child slices passively inside the spread or execute aggressively across the spread based on remaining execution time and queue fill probability.

### C. Proprietary Production MM Utilities (`mm_prod_utils`)
An advanced, private library containing live routines for proprietary passive market-making. Implementation details are private and held in separate repositories. These routines can overrule or extend the public interface.

### D. Proprietary Production Optimal Execution Utilities (`exec_prod_utils`)
An advanced, private library containing live routines for proprietary directional execution. Implementation details are private and held in separate repositories. These routines can overrule or extend the public interface.

---

## 3. OCaml Library Module Signature

We define the interface for these libraries in OCaml to allow strategies to import them natively:

```ocaml
(* mm_utils.mli - Public Market Making Utilities *)
module MarketMakingUtils : sig
  type active_order = { id : int; price : int; size : int }
  type desired_quote = { price : int; size : int }

  type action =
    | Submit of int * int * Models.side (* price, size, side *)
    | Cancel of int (* order_id *)
    | Modify of int * int (* order_id, new_size *)

  val reconcile : active_order list -> desired_quote list -> Models.side -> action list
  val calculate_volatility_stop : int -> int -> int -> bool (* bid, ask, max_spread -> stop_quoting *)
end

(* exec_utils.mli - Public Directional/Optimal Execution Utilities *)
module OptimalExecutionUtils : sig
  type trajectory_params = {
    total_volume : int;
    time_horizon_secs : int;
    risk_aversion : float;
    market_impact_coefficient : float;
  }

  val calculate_almgren_chriss_slice : trajectory_params -> elapsed_secs:int -> current_position:int -> int
  val generate_twap_slices : total_size:int -> duration_secs:int -> interval_secs:int -> int list
end
```

---

## 4. Integration with VMS Backtesting & Live Routing

1.  **Generic Backtesting**: In simulation mode, the Python/OCaml strategy imports `mm_pub_utils` or `exec_utils` to manage its simulated orders on the VMS order book.
2.  **Generic Public Release**: VMS can be released publicly with the core verified matching engine, `mm_pub_utils` (simple market-making tools), and `exec_pub_utils` (Almgren-Chriss optimal execution). This provides a complete, robust, and academic-grade framework for both passive and active strategy research.
3.  **Proprietary Live Deployment**: At the company level, the public repository is cloned, and the private `mm_prod_utils` library and `exec_prod_utils` are linked. The live strategy runs on the exact same VMS matching kernel, using the private utility libraries to route real trades to the live exchange connection wrapper.

---

## 5. Repository and Deployment Workflow (Public/Private Separation)

To protect intellectual property while maintaining an open-source presence, the code and build process are structured to ensure absolute separation between public utilities and proprietary trading models. Strategies remain private always (except for a few sample strategies).

```
       [ Public GitHub Repository ]
      - Core Verified Matching Engine
      - mm_pub_utils (Standard Quoter)
      - exec_utils (Almgren-Chriss)
                 |
                 v (Clone / Pull)
       [ Internal Company Build ] <--- [ Private Local Repository ]
       - Standard LOB Simulators        - mm_prod_utils (Proprietary)
                 \                      - exec_prod_utils (Proprietary)
                  \                    /
                   v                  v
          [ Compiled Live Production Executable ]
```

### A. Public Git Repository
The public repository contains the core verified matching engine (`extracted_proofs`), the public market-making library (`mm_pub_utils`), and the active optimal execution library (`exec_utils`). This codebase has no references to private network layout, company-specific trade managers, or proprietary pricing models.

### B. Private Company Git Repository
The proprietary execution libraries (`mm_prod_utils` / `exec_prod_utils`) are developed and hosted exclusively on a private internal repository. This codebase is never pushed to the public GitHub server.

### C. Build-Time Dependency Linking
During production build compilation:
1.  The internal CI/CD pipeline pulls the public VMS core codebase.
2.  The pipeline pulls the private `mm_prod_utils` repository locally.
3.  Dune compiles both libraries and links them into the final production binary.
4.  This allows your live trading systems to run on the standardized public matching engine without leaking any proprietary execution logic.

---

## 6. Real-Time Microstructure Data & Feature Streaming Pipeline

For trading strategies to make accurate pricing and execution decisions, they must receive high-fidelity, real-time data feeds and running microstructure metrics directly from the matching engine. VMS computes these features efficiently in native OCaml and streams them via binary/JSON IPC to the strategy level, keeping the strategy code clean and fast.

```
+-------------------------------------------------------------------------------+
|                        OCAML FEED & FEATURE GENERATOR                         |
|  - Aggregates Tick events dynamically                                         |
|  - Computes: L2 Book Depth, Trades, OHLCV, cancels volume, Hawkes intensities |
+-------------------------------------------------------------------------------+
                                       |
                                       v (Streams via IPC / FFI / Socket)
+-------------------------------------------------------------------------------+
|                         STRATEGY CONTROLLER LAYER                             |
|  - Receives pre-computed features                                            |
|  - Evaluates proprietary alpha models & optimal execution trajectories        |
+-------------------------------------------------------------------------------+
```

### A. Raw Order Book & L2 Data
On every book update, the strategy has access to:
*   **Top of Book (L1)**: Best Bid Price/Qty (`bid0`, `bqty0`) and Best Ask Price/Qty (`ask0`, `aqty0`).
*   **Deep Book Depth (L2)**: Bids and asks down to $N$ levels deep (e.g., cumulative volume at depth 5: `bqty_depth_5`, `aqty_depth_5`).
*   **Last Trade Log**: Price, size, and direction (Buy/Sell sign indicator based on crossing direction) of the most recent execution.

### B. Bar-Level & Rolling Window Aggregates
VMS maintains rolling buffers to aggregate ticks over custom time windows (e.g., 1-second, 5-second, or 1-minute intervals) to calculate:
*   **OHLCV**: Open, High, Low, Close prices, and Total traded volume.
*   **Volume Directionality**:
    *   **Up-Volume**: Cumulative trade size initiated by aggressive buyers.
    *   **Down-Volume**: Cumulative trade size initiated by aggressive sellers.
*   **Cancellation Rates**:
    *   **Up-Cancels**: Total cancellation size on the Bid side (shows buying queue evaporation).
    *   **Down-Cancels**: Total cancellation size on the Ask side (shows selling queue evaporation).

### C. Advanced Microstructure & Point-Process Features
VMS computes advanced statistical features over time-series streams to capture high-frequency dynamics:
*   **Order Book Imbalance (OI)**: The instantaneous ratio of bid volume to total volume at the top levels:
    $$\text{OI} = \frac{\text{bqty0} - \text{aqty0}}{\text{bqty0} + \text{aqty0}}$$
*   **Hawkes Process Event Intensities**: Running excitation intensities for market trades, submits, and cancels. This models the self-exciting, clustering behavior of high-frequency events (e.g., how a cancel cascade triggers further cancels).
*   **Queue Dynamics (Time-to-Fill / Time-to-Cancel)**: Running survival probabilities estimating the expected time-to-fill (or queue position decay) for a passive order resting at a given queue depth, computed from the current trade throughput and cancel velocity.
