# The Verified Market Simulator (VMS)

A state-of-the-art, high-performance quantitative backtesting engine and limit order book (LOB) simulator written in OCaml. The core matching engine is formally verified in **Coq** and extracted to OCaml, guaranteeing mathematical correctness and structural invariants (e.g., AVL tree balance, time-priority execution queues) during high-frequency simulation runs.

---

## 1. System Architecture

VMS is designed with a decoupled, abstract interface structure, supporting both native OCaml in-memory strategies and external multi-language models.

```
                  ┌─────────────────────────────────────────┐
                  │          LOBSTER Tick Feed              │
                  │   (.tvms zero-copy memory-mapped file)  │
                  └────────────────────┬────────────────────┘
                                       │
                                       ▼
                  ┌─────────────────────────────────────────┐
                  │      Coq-Verified Matching Engine       │
                  │   (Extracted AVL Book & Vol-Queues)     │
                  └────────────────────┬────────────────────┘
                                       │
                  ┌────────────────────┴────────────────────┐
                  ▼                                         ▼
   [Mode A: Native In-Process]               [Mode B: Subprocess IPC]
 ┌───────────────────────────┐             ┌───────────────────────────┐
 │   FeedHandler / Gateway   │             │    Subprocess Harness     │
 │ (In-Memory Abstract APIs) │             │  (Binary Struct Pipes)    │
 └─────────────┬─────────────┘             └─────────────┬─────────────┘
               │                                         │
               ▼                                         ▼
 ┌───────────────────────────┐             ┌───────────────────────────┐
 │   Native OCaml Strategy   │             │   External C++/Python/Go  │
 │ (e.g., MeanRev / AS MM)   │             │   Strategy (runs via OS)  │
 └───────────────────────────┘             └───────────────────────────┘
```

### Key Execution Modes:
*   **In-Process Native OCaml Mode**: Run strategies directly in-process through abstract OCaml interfaces. Bypasses OS pipes entirely, executing backtests at **~330,000+ messages/second** (sub-microsecond latencies).
*   **Subprocess Binary IPC Mode**: Run strategies written in C++, Python, Rust, or Go. Communicates via low-overhead binary-packed structs (`=Bbqqqqqqqqqq`) over standard input/output pipes.

---

## 2. Core Libraries & Mathematical Models

The simulator exposes quantitative primitives and execution models inside `simulator_lib`:

### Market Making Utilities (`Mm_utils`)
*   **Queue-Diffing Reconciler**: Preserves time precedence and matches active orders against public tick book shifts.
*   **Reservation Prices**: Solvers for Avellaneda-Stoikov optimal bid/ask inventory skewing.
*   **Volatility Stops**: Rolling standard deviation boundary calculations.
*   **Pre-Trade Risk Gates**: Independent safety controller that blocks aggressive crossed orders to enforce passive-only quoter logic.

### Optimal Execution Utilities (`Exec_utils`)
*   **TWAP/VWAP Slicers**: Slices parent orders into optimal passive/aggressive child order chunks.
*   **Almgren-Chriss Trajectories**: Natively implements the Almgren-Chriss model (`Exec_utils.AlmgrenChriss`) to calculate optimal discrete position trajectories based on risk aversion, volatility, and market impact.
*   **Cartea-Jaimungal Skews**: Natively implements the Cartea-Jaimungal model (`Exec_utils.CarteaJaimungal`) to compute drift-adjusted target inventory boundaries under dynamic execution hazards.

---

## 3. Data Retrieval & Preprocessing

VMS uses optimized `.tvms` files (zero-copy memory-mapped binary layouts) for historical feed streaming. You can generate these files from LOBSTER CSV archives or Databento API MBP-10 streams.

### A. Downloading LOBSTER Data
VMS includes a scraper tool to query and download historical Level 2 LOB data from your php.lobsterdata.com account.
1. Define your credentials in your shell environment:
   ```bash
   export LOBSTER_USER="your_email@domain.com"
   export LOBSTER_PWD="your_password"
   ```
2. Query available dataset IDs:
   ```bash
   python3 scripts/download_lobster.py --list
   ```
3. Download and extract a dataset by ID:
   ```bash
   python3 scripts/download_lobster.py --id <archive_id> --output data/archives/AAPL.7z --extract
   ```

### B. Pulling Databento MBP-10 Data
The Databento utility streams MBP-10 market data directly and compiles it to `.tvms` binary format.
1. Define your API key:
   ```bash
   export DATABENTO_API_KEY="your_api_key"
   ```
2. Download CME Index Futures (continuous front-month contract):
   ```bash
   python3 scripts/download_databento.py ES.c.0 2025-03-03 --dataset GLBX.MDP3 --output-dir data/ES/
   ```
3. Download Nasdaq Equities (e.g., Apple):
   ```bash
   python3 scripts/download_databento.py AAPL 2026-03-02 --dataset XNAS.ITCH --output-dir data/AAPL/
   ```

### C. Preprocessing LOBSTER CSVs into TVMS Format
If you already have extracted LOBSTER message and orderbook CSV files, compile them using the preprocessor:
```bash
python3 src/preprocessor/main.py \
  data/AAPL/AAPL_2026-03-02_message.csv \
  data/AAPL/AAPL_2026-03-02_orderbook.csv \
  data/AAPL/AAPL_2026-03-02.tvms
```

---

## 4. Sample Data Repository Layout

Below is a **suggested sample schema** for organizing backtest files within the `data/` folder. This structure isolates raw compressed files from the active memory-mapped backtest streams, ensuring scalability across multiple assets and years.

```
data/
├── <TICKER>/        # E.g., AAPL/, META/, NVDA/ - holds raw parsed daily .tvms binary streams.
├── ES/              # CME Index Futures (e.g., E-mini S&P 500 ES.c.0 .tvms files)
├── archives/        # Raw, compressed downloads (.7z or .zip archives) to keep active directories clean.
├── logs/            # Backtest outcome data, including trades_log.csv and bar_logs.csv.
│   └── temp/        # Temporary binary matching caches (.bin files) generated during IPC runs.
└── plots/           # Performance reports, PnL curves, and equity plots (.png output files).
```

---

## 5. Building & Running

### Requirements
Ensure you have the environment activated via Nix:
```bash
nix develop
```

### Compile the Engine & Strategies
Compile the main engine, native runners, and tests using Dune:
```bash
opam exec -- dune build
```

### Run Unit & Integration Tests
Run unit tests for Coq proofs, mm_utils, and optimal execution slicers:
```bash
opam exec -- dune test
```

---

## 6. Execution Benchmarks

### A. Run the Native In-Process OCaml Strategy
To run a native OCaml strategy in-memory with maximum throughput:
```bash
_build/default/simulator/bin/mean_reversion_runner.exe data/AAPL/AAPL_2026-03-02.tvms -latency-us 5
```
*Performance: Processes ~2.5 million messages in **9.4 seconds** (~266,000 msg/sec).*

### B. Run an External Subprocess Strategy (e.g., Python)
To run the simulator against an external python strategy over binary IPC pipes:
```bash
_build/default/simulator/bin/main.exe data/AAPL/AAPL_2026-03-02.tvms -strategy "python3 scripts/bar_ewma_mean_reversion.py low" -latency-us 5
```
*Performance: Processes the same day in **~5.5 minutes** (~1,440 msg/sec due to OS context-switching overhead).*