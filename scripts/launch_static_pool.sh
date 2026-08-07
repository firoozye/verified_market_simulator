#!/bin/bash
# scripts/launch_static_pool.sh
# Runs the OCaml broker to schedule backtests across core-bound worker processes

INPUT_DIR=${1:-"data/AAPL"} # Default to AAPL directory or pass custom directory
WORKERS=${2:-4}             # Default to 4 parallel workers
CORES_PER_WORKER=${3:-4}    # Default to 4 CPU cores per worker (bound via taskset)
LATENCY_US=${4:-5}          # Execution latency limit in microseconds

echo "=== Launching Static Worker Pool ==="
echo "Input Directory: $INPUT_DIR"
echo "Workers: $WORKERS"
echo "Cores per Worker: $CORES_PER_WORKER"
echo "Latency: $LATENCY_US us"
echo "Rebuilding project..."

# Rebuild binaries first
opam exec -- dune build

# Execute coordinator in multi-ticker mode
opam exec -- dune exec coordinator -- \
  -multi-ticker \
  -input "$INPUT_DIR" \
  -workers "$WORKERS" \
  -cores-per-worker "$CORES_PER_WORKER" \
  -latency-us "$LATENCY_US"
