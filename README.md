# The Verified Market Simulator (VMS)

A functionally pure, formally verified limit order book simulator and matching engine written in Rocq (Coq) and extracted to OCaml for high-throughput financial backtesting.

## Overview

The Verified Market Simulator combines machine-checked formal guarantees with high performance on order-by-order (L3) financial market feeds:

- **Formally Verified Kernel:** The core matching engine, queue management, volume consistency invariants, delta tracking, and trace refinement are specified and proven in Rocq (Coq) without axioms (`coqchk` reports `Axioms: <none>`).
- **Purely Functional Matching Engine:** The state transition kernel is purely functional, eliminating mutable reference cells and mutable loops.
- **Size-Augmented Tree Queue:** Orders rest in $O(\log n)$ size-augmented balanced binary search trees proven homomorphic to list-based price-time priority queues.
- **OCaml Extraction:** The verified Rocq specifications extract directly into native OCaml modules with unboxed integer comparisons and unboxed integer tags.
- **High Throughput:** Replays real-world market datasets at ~1.0M+ messages per second on standard hardware and HPC cluster nodes.

## Architecture & Codebase Structure

The codebase is organized into a formally verified core, layered OCaml libraries, and high-performance execution runners:

- **Verified Core (`simulator/proofs/`):** Purely functional specification, tree queue refinement, trace equivalence, and `ValidMessage` decider proven in Rocq without axioms. Dune extracts the verified modules on every build without checking in extracted code.
- **Layered Dune Libraries (`simulator/lib/`):**
  - **Data Layer (`vms_data` in `simulator/lib/data/`):** Zero-allocation, mmap-backed `Tvms` binary format codec, preprocessor, canonical events, and replay manifests.
  - **Engine Kernel (`vms_engine` in `simulator/lib/engine/`):** Matching kernel facade (`Market_book`), order tracking (`Execution_book`), portfolio state (`Algo_book`), reference implementations, and binary state serialization (`Io`). All wrappers route exclusively through `Market_book` rather than accessing extracted Rocq modules directly.
    - `Market_book.process_message`: Guarded total state transition, dynamically validating feed invariants via the extracted `tree_safe_process_message` to reject malformed messages safely.
    - `Market_book.process_message_unchecked`: Unguarded state transition for benchmark loops and feeds proven valid ahead-of-time, executing without dynamic check overhead.
  - **Strategies (`vms_strategies` in `simulator/lib/strategies/`):** Built-in quantitative strategies, including Avellaneda-Stoikov quoting (`Fast_quoter`), mean-reversion with slow-signal corridors (`Mean_reversion_strategy`, `Slow_signal`), and execution slicing.
  - **Shell & Harnesses (`vms_shell` in `simulator/lib/shell/`):** CLI argument parsing and validation (`Cli_config`), replay coordinator (`Replay_runner`), CPU domain core pinning (`Affinity`), and abstract feed/gateway interfaces (`Feed_handler`, `Execution_gateway`, `Simulated_harness`).
  - **Umbrella Library (`simulator_lib`):** Re-exports all sub-libraries for backward compatibility with existing runners and benchmarks.
- **Clean CLI Separation (`simulator/bin/main.ml`):** CLI argument validation is handled by `Cli_config`, and the replay execution loop is isolated in `Replay_runner`, keeping `main.ml` as a concise entry point.
- **Input Validation & Book Initialization:** Event types and order directions are strictly validated on ingest. Initial book snapshots are populated via `Execution_book.initialize_from_orders`, ensuring non-positive prices and sizes fail loudly across all runners.
- **Python Data Pipeline vs. Prototype:**
  - `src/`: Production Python modules for TVMS v1 dense binary serialization (`src/binary_format/`) and high-precision nanosecond CSV preprocessing (`src/preprocessor/`).
  - `legacy/python_simulator/`: Archived unverified Python prototype and historical strategy scripts preserved for reference.
- **Harnesses & Runners (`simulator/bin/`):** Multicore execution coordinator, stride-based parallel runners, and mean-reversion trading strategy drivers.
- **Ablation Benchmarks (`simulator/bench/`):** Contemporary and historical ablation benchmark harnesses comparing verified tree and list kernels against hand-written OCaml, C++20, and `hftbacktest` baselines.
- **Test Suite (`dune test`):** Runs the full automated test suite, including data structure unit tests, strict input validation, mock simulation harnesses, differential engine conformance, and cross-language TVMS roundtrip testing between Python and OCaml.

## Environment & Prerequisites

The simulator is built with OCaml (5.x) and Dune, and can be managed via Nix or OPAM.

### Setting `VMS_DIR`

All scripts and cluster runners support the `$VMS_DIR` environment variable, which points to the repository root:

```bash
# Optional: define in your ~/.bashrc or terminal session
export VMS_DIR="$HOME/dev/verified_market_simulator"
```

If `$VMS_DIR` is not explicitly set, scripts automatically default to the current working directory (`$PWD`).

## Building the Simulator

### With OPAM
```bash
# Build the simulator and CLI tools
dune build simulator/bin/main.exe simulator/bin/mean_reversion_runner.exe

# Run the test suite (unit tests and extended differential engine tests)
dune test
```

### With Nix
```bash
nix develop -c dune build simulator/bin/main.exe
```

## Running the Simulator

To replay a preprocessed dense binary feed:

```bash
dune exec simulator/bin/main.exe -- data/output_dense.bin
```

To run with an external strategy process over standard input/output:

```bash
dune exec simulator/bin/main.exe -- data/output_dense.bin -strategy "python3 scripts/json_mean_reversion_strategy.py"
```

## High-Performance Cluster Execution (Grid Engine / `qsub`)

The `scripts/` directory contains batch submission scripts for Grid Engine / SGE clusters:

- `scripts/qsub_single_core_benchmark.sh`: Replays single-core dense binary benchmarks inside a Singularity container.
- `scripts/qsub_multiticker_parallel.sh`: Runs 5 concurrent ticker backtest simulations (AAPL, META, ORCL, GOOG, NVDA).
- `scripts/qsub_cpp_benchmark.sh`: Replays against the reference C++ baseline engine.

When submitting to Grid Engine clusters (e.g., UCL Computer Science cluster):

```bash
qsub -R y -l tmem=16G -l h_vmem=16G scripts/qsub_single_core_benchmark.sh
qsub -R y -l tmem=16G -l h_vmem=16G scripts/qsub_multiticker_parallel.sh
```

## Formal Verification

Proof scripts are located in `simulator/proofs/`:

- `MarketBook.v`: Specification of limit order book state, liquidity reduction, and global invariants.
- `SizeAugmentedQueue.v` & `SizeAugmentedQueueProofs.v`: Size-augmented tree queue implementation and equivalence proofs.
- `TreeBook.v`: Tree-based matching engine extracted to OCaml.
- `TreeRefinement.v`: Full trace refinement proving equivalence between the tree engine and specification.
- `DeltaSoundness.v`: Theorems ensuring delta calculations over resolved targets are exact.
- `ValidMessageDecider.v`: Extracted decider for the `ValidMessage` precondition.

To check all proofs without axioms:

```bash
bash scripts/run_proof_checker.sh
```

## License

MIT License.
