# The Verified Market Simulator

A high-performance, purely functional limit order book simulator designed for backtesting trading algorithms using LOBSTER data.

[Tooling Documentation](./docs/tooling.md)

## How to Run the Simulator with a Strategy

### 1. Obtain LOBSTER Data
You will need historical Level 2 limit order book data from LOBSTER. Specifically, you need the **message** file and the **orderbook** file for a particular ticker and date.
A typical depth is 10 levels, but the simulator can support varying depths. 

Example files:
- `AAPL_2026-01-02_34140000_57660000_message_10.csv`
- `AAPL_2026-01-02_34140000_57660000_orderbook_10.csv`

Place these `.csv` files into the `data/` directory.

### 2. Preprocess the Data
The simulator requires the LOBSTER data to be converted into a highly optimized Dense Binary Format. This drops hidden executions and structures the data for direct `mmap` zero-copy parsing in OCaml.

Run the Python preprocessor, passing the message file, the orderbook file, and the desired output binary path:

```bash
nix develop -c python src/preprocessor/main.py data/AAPL_2026-01-02_34140000_57660000_message_10.csv data/AAPL_2026-01-02_34140000_57660000_orderbook_10.csv data/output.bin
```

*Note: The environment and dependencies are managed strictly via Nix.*

### 3. Run the Simulator with a Strategy
Once you have your `output.bin` file, you can run the OCaml matching engine and attach an external algorithmic strategy. The simulator will pause and communicate with your strategy process over `stdio` using JSON.

We provide a few example strategies in the `scripts/` directory:
- `json_mean_reversion_strategy.py`: A simple mean reversion algorithm.
- `dummy_strategy.py`: A minimal skeleton for custom strategies.

To run the simulator against the preprocessed binary and attach the Mean Reversion strategy:

```bash
nix develop -c dune exec simulator/bin/main.exe -- data/output.bin -strategy "python3 scripts/json_mean_reversion_strategy.py"
```

If you want to run the dummy strategy instead:

```bash
nix develop -c dune exec simulator/bin/main.exe -- data/output.bin -strategy "python3 scripts/dummy_strategy.py"
```

### Writing Your Own Strategy
You can write strategies in any language, as long as it reads market state JSON from `stdin` and writes JSON action commands (like placing or canceling orders) to `stdout`. Just point the `-strategy` flag to the command that executes your agent.