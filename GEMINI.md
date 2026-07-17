# The Verified Market Simulator - AI Assistant Notes

## Overview
This repository contains a high-performance, functionally pure market simulator designed to run on **LOBSTER data**. It simulates a limit order book environment to backtest algorithmic trading strategies. 

## Architectural Paradigm
WE WANT FUNCTIONAL, WE WANT STATELESS TO AVOID STATE BUGS AND TO EASE FORMAL VERIFICATION.
The core matching engine has been entirely rewritten in **OCaml** to be purely functional (no `ref` cells or mutable state loops). This allows us to mathematically prove invariants using Rocq (`coq-of-ocaml`).

## Codebase Structure & The Moving Parts

### 1. The Preprocessor (Python)
LOBSTER datastreams are highly lossy (especially around iceberg order replenishment). To make the datastream compatible with a pure matching engine, we must preprocess the data.
- **Location:** `src/preprocessor/main.py`
- **Responsibilities:**
  - Reads raw LOBSTER CSVs.
  - Converts **Event 4** (ExecuteVisible) into aggressive **Event 1** (Submit) messages with synthetic IDs.
  - Drops **Event 5** (ExecuteHidden) completely, as they corrupt book state when tracked purely.
  - Serializes the cleaned stream into a highly optimized **Dense Binary Format**.
- **How to run:** `nix develop -c python src/preprocessor/main.py` (Outputs to `data/output.bin`)

### 2. Dense Binary Format
To bridge the gap between Python and OCaml with maximum performance, we use a custom binary format (`src/binary_format/`). The preprocessor writes to it, and OCaml reads from it sequentially.

### 3. The Simulator Engine (OCaml)
The pure functional matching engine and backtesting orchestrator.
- **Location:** `simulator/lib/market_book.ml` (Core Logic), `simulator/lib/algo_book.ml` (Algorithm State), `simulator/lib/execution_book.ml` (Simulation Coordinator), `simulator/bin/main.ml` (Entrypoint).
- **Responsibilities:**
  - Reads `data/output.bin`.
  - Maintains the historical limit order book state functionally (`OrderMap` and `PriceMap` AVL trees).
  - Coordinates algorithm orders alongside historical events, accurately applying passive ghost fills and tracking algorithm PnL/Position.
  - Pauses execution and syncs JSON market state + fills to an external strategy process over `stdio`.
- **How to run:** `nix develop -c dune exec simulator/bin/main.exe`
- **How to run with a Strategy:** `nix develop -c dune exec simulator/bin/main.exe -- data/output.bin -strategy "python3 scripts/json_mean_reversion_strategy.py"`

### 4. Formal Verification (In Progress)
We are using `rocq-of-ocaml` (formerly `coq-of-ocaml`) to translate our pure `market_book.ml` into Rocq (Coq) to prove exchange invariants (Non-Crossing, Conservation of Liquidity, Price-Time Priority). We will use a Refinement Proof strategy (Abstract List Spec vs. AVL Tree Implementation) to simplify the proofs.
- **Proof Directory:** `simulator/proofs/`

## Testing & Validation
### Snapshot Tests for Parity
To ensure our pure functional matching engine perfectly tracks reality, we export the OCaml order book state into LOBSTER's CSV format and diff it against the actual LOBSTER snapshot files.
- **Integration Test Script:** We have a script at `scripts/compare_snapshots.py` that automatically runs the OCaml simulator, extracts its final EOD snapshot (`data/ocaml_test_book.csv`), and compares it level-by-level against the corresponding line in the real LOBSTER orderbook.
  - **Run:** `python scripts/compare_snapshots.py <message_0.csv> <orderbook_10.csv> [message_10.csv]`
- **Pure Order Matching Achieved**: The OCaml simulator is now a completely functional matching engine, perfectly processing over 4.3M messages. We resolved a critical queue progression bug that was silently dropping remaining orders when an aggressive sweep perfectly matched an order size. 
  - **The LOBSTER MinQty Anomaly**: We identified that while our simulator strictly follows price-time priority, Nasdaq ITCH occasionally violates pure time priority due to hidden constraints on incoming orders (such as Minimum Quantity (MinQty) routing). For example, an aggressive MinQty order will bypass a small odd-lot limit order at the head of the queue to match against a larger round-lot order behind it. Since LOBSTER only records the final execution against the round-lot (and hides the aggressive order's constraints), a pure functional matching engine cannot natively predict the skip and will erroneously match the odd-lot first.
  - **Accepting the Drift**: Because "getting rid of matching" (by hardcoding executions to target IDs) defeats the purpose of the functional simulator, we accept the resulting slight drift as an unavoidable reality of matching against LOBSTER streams without proprietary incoming order details. The simulator's robust exception handling ensures it correctly absorbs these drifts and continues processing.

## Tooling & Environment
- **Python:** Target 3.14 (`ruff`, `basedpyright`).
- **OCaml:** Target 5.x (`dune`, `ocaml-lsp`).
- **Nix:** We use `flake.nix` to maintain deterministic tooling. We rely on Nix strictly, completely avoiding local `opam` state mutation!

## How to use this file
This `GEMINI.md` file exists purely to help new instances of an AI agent get up to speed quickly without needing to grep through everything. Please update it with new architectural decisions, ongoing task contexts, or learned preferences if you make significant changes to the project structure!
