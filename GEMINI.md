# The Verified Market Simulator - AI Assistant Notes

## Overview
This repository contains a high-performance, functionally pure market simulator designed to run on **LOBSTER data**. It simulates a limit order book environment to backtest algorithmic trading strategies. 

## Architectural Paradigm
WE WANT FUNCTIONAL, WE WANT STATELESS TO AVOID STATE BUGS AND TO EASE FORMAL VERIFICATION.
The core matching engine has been entirely rewritten to be purely functional (no `ref` cells or mutable state loops). Because we want ironclad guarantees, we write the core logic and state types directly in **Rocq (Coq)** and use **Coq Extraction** to generate the OCaml code for the simulator.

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
- **Location:** `simulator/lib/models.ml` (Core types & map declarations), `simulator/lib/market_book.ml` (OCaml wrapper around Coq), `simulator/lib/algo_book.ml` (Algorithm State), `simulator/lib/execution_book.ml` (Simulation Coordinator), `simulator/bin/main.ml` (Entrypoint).
- **Library Structure:** Defined in `simulator/lib/dune`, splitting data structures into `simulator_models` (`models.ml`) to allow Coq extraction to link directly to OCaml native types.
- **Native Int Optimization:** Uses `int_of_int64_safe` in `main.ml` to parse 63-bit unboxed integers on 64-bit systems, eliminating GC allocation pressure.
- **Responsibilities:**
  - Reads `data/output.bin`.
  - Maintains the historical limit order book state functionally.
  - Coordinates algorithm orders alongside historical events, accurately applying passive ghost fills and tracking algorithm PnL/Position.
  - Pauses execution and syncs JSON market state + fills to an external strategy process over `stdio`.
- **How to run:** `nix develop -c dune exec simulator/bin/main.exe`
- **How to run with a Strategy:** `nix develop -c dune exec simulator/bin/main.exe -- data/output.bin -strategy "python3 scripts/json_mean_reversion_strategy.py"`

### 4. Formal Verification (Rocq / Coq) & Extraction Architecture
Instead of verifying OCaml code directly, we write our core data structures and matching engine logic in Rocq and extract it to OCaml via `dune` (`market_book_extracted.ml`). `simulator/proofs/MarketBook.v` is the list-queue specification; `simulator/proofs/TreeBook.v` is the tree-queue engine that is actually extracted (`tree_process_message`); `simulator/proofs/TreeRefinement.v` proves the tree engine refines the specification, so no queue operation is swapped in by `Extract Constant` any more. `simulator/proofs/DeltaSoundness.v` holds the queue-position delta soundness theorems.
- **Proof Directory:** `simulator/proofs/`
- **Extraction Strategy (Option A - Verified Pure Engine):** Merged from `dev-vibes-optimized`. Extracts the formally verified Rocq engine (`TreeBook.tree_process_message`) while linking to native OCaml data types:
  - **Unboxed Integer Comparisons:** Extracts Coq `comparison` (`Eq`/`Lt`/`Gt`) to primitive OCaml integers (`0`/`-1`/`1`) in `Extraction.v` (`Z.compare`, `Pos.compare`), avoiding heap-allocated comparison tags.
  - **Native Map Delegation:** Maps `OrderMap` and `PriceMap` directly to standard OCaml `Map.Make(Int)` (`Models.OrderMap` / `Models.PriceMap`), replacing Peano `nat` tree height balancing in Coq `FMapAVL`.
  - **Native Tail-Recursive List Operations:** Redirects `rev`, `app`, `map` to OCaml standard `List.rev`, `List.append`, `List.map`.
- **Verification Technique (Refinement):** Because the production matching engine uses highly optimized, tail-recursive accumulator functions (like `filter_and_shift`), we use a **Two-Tier Refinement** approach. We write a clean, non-tail-recursive Spec function, prove invariants on the Spec, and then formally prove that the heavily optimized implementation is strictly equivalent to the Spec.
- **Proven Invariants:**
  - `filter_and_shift_length`: Shifting or deleting orders mathematically guarantees no artificial inflation of the queue length (no synthetic ghost orders are created).
  - `filter_and_shift_preserves_elements`: When the engine searches a queue to delete or cancel a specific target order, it is mathematically proven to never drop or lose any other un-targeted orders from the book.
  - `ValidLevel` and `ValidBook`: Global and level-specific state invariants enforcing structural consistency:
    - `ValidQueue`: Order mappings in the global state perfectly align with queue contents (no dangling or missing pointers).
    - `NoDup_OIDs`: A queue never contains duplicate order IDs.
    - `queue_volume`: The sum of all order sizes in a queue matches the cached `total_volume` at that price level exactly.
  - `apply_queue_reduction_valid`: Mathematically proved that core liquidity reductions (Cancels, Deletes, Executions) inherently preserve `ValidLevel` invariants, meaning it is impossible for these events to corrupt the LOB state.
  - `ValidLevel_other`, `ValidQueue_other`, `queue_volume_other`: Formally proved that updating or removing an order from one price level does not corrupt or distort order maps and volume tracking of un-targeted price levels.
  - `reduce_liquidity_valid`: Formally verified that `reduce_liquidity` preserves global `ValidBook` state across all reduction message types.
  - `process_initial_order_valid`: Formally verified that `process_initial_order` (Submit events) maintains valid book invariants upon adding new liquidity.
  - `process_message_valid`: **Top-Level Theorem**: Mathematically proved that processing ANY valid message (Submit, Cancel, Delete, ExecuteVisible, ExecuteHidden, or non-standard events) on a valid Limit Order Book yields a sound, consistent, and valid Limit Order Book.
  - `tree_enqueue_equiv` & `tree_cancel_equiv`: Formally proved that enqueuing orders, or canceling/updating an order's size in the optimized $O(\log n)$ Size-Augmented Tree perfectly matches the behavior of the $O(n)$ list-based queue. This is verified by reasoning about lists and proving homomorphism via `queue_rev_list_go`, guaranteeing that the tree swap introduces absolutely zero state discrepancies.

### 5. Documentation & Refactoring Plans
- **Detailed Bottleneck & Benchmark Docs:** `docs/ANNOTATED_CHANGES.md` and `docs/benchmark_comparison.md`.
- **Refactoring Plans Directory:** `plans/` contains architectural design documents:
  - `plans/refactoring_augmented_tree_plan.md`: Design to replace the $O(n)$ list-based queue (`queue_rev`) with an $O(\log n)$ size-augmented Red-Black tree via a homomorphic queue interface in Coq. *(Note: This has now been fully implemented, extracted, and mathematically verified in `SizeAugmentedQueueProofs.v`!)*
  - `plans/high_performance_verification_strategies.md`, `plans/strategy_a_implementation_plan.md`, `plans/rocq_ocaml_compilation_and_extraction_guide.md`.

## Testing & Validation
### Snapshot Tests for Parity
To ensure our pure functional matching engine perfectly tracks reality, we export the OCaml order book state into LOBSTER's CSV format and diff it against the actual LOBSTER snapshot files.
- **Integration Test Script:** We have a script at `scripts/compare_snapshots.py` that automatically runs the OCaml simulator, extracts its final EOD snapshot (`data/ocaml_test_book.csv`), and compares it level-by-level against the corresponding line in the real LOBSTER orderbook.
  - **Run:** `python scripts/compare_snapshots.py data/AAPL_2026-01-02_24900000_57900000_message_0.csv data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv data/AAPL_2026-01-02_34140000_57660000_message_10.csv`
- **Pure Order Matching Achieved**: The OCaml simulator is now a completely functional matching engine (no synthetic injection or matching logic!), perfectly processing over 4.3M messages. We achieved **100% parity** with the final LOBSTER snapshot. 
  - **The LOBSTER Ghost Order Anomaly Resolved**: LOBSTER level 10 feeds silently bubble up out-of-depth orders without emitting Submits. By using the full depth `message_0.csv` feed starting from pre-market (06:55), our engine correctly tracks every single order natively without needing complex pre-existing order discovery passes. The engine now purely state-tracks `Submit`, `Cancel`, `Delete`, and `ExecuteVisible`.

## Tooling & Environment
- **Python:** Target 3.14 (`ruff`, `basedpyright`).
- **OCaml:** Target 5.x (`dune`, `ocaml-lsp`).
- **Nix:** We use `flake.nix` to maintain deterministic tooling. We rely on Nix strictly, completely avoiding local `opam` state mutation!

## How to use this file
This `GEMINI.md` file exists purely to help new instances of an AI agent get up to speed quickly without needing to grep through everything. Please update it with new architectural decisions, ongoing task contexts, or learned preferences if you make significant changes to the project structure!
