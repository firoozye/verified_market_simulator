#!/bin/bash
# scripts/run_parallel_benchmark.sh
# Runs 5 native backtests in parallel to measure multicore processing speed

mkdir -p data/logs

eval $(opam env --switch=5.2.0 2>/dev/null || true)
dune build simulator/bin/mean_reversion_runner.exe

echo "=== Starting 5 Tickers Parallel Local Benchmark ==="
echo "Tickers: AAPL, META, ORCL, GOOG, NVDA"
echo "Date: March 2, 2026"
echo "Starting native OCaml processes..."

START_TIME=$(date +%s.%N)

# Launch native runners in parallel
_build/default/simulator/bin/mean_reversion_runner.exe data/AAPL/AAPL_2026-03-02.tvms -latency-us 5 > data/logs/aapl_benchmark.log 2>&1 &
PID_AAPL=$!

_build/default/simulator/bin/mean_reversion_runner.exe data/META/META_2026-03-02.tvms -latency-us 5 > data/logs/meta_benchmark.log 2>&1 &
PID_META=$!

_build/default/simulator/bin/mean_reversion_runner.exe data/ORCL/ORCL_2026-03-02.tvms -latency-us 5 > data/logs/orcl_benchmark.log 2>&1 &
PID_ORCL=$!

_build/default/simulator/bin/mean_reversion_runner.exe data/GOOG/GOOG_2026-03-02.tvms -latency-us 5 > data/logs/goog_benchmark.log 2>&1 &
PID_GOOG=$!

_build/default/simulator/bin/mean_reversion_runner.exe data/NVDA/NVDA_2026-03-02.tvms -latency-us 5 > data/logs/nvda_benchmark.log 2>&1 &
PID_NVDA=$!

# Wait for all processes to finish
wait $PID_AAPL $PID_META $PID_ORCL $PID_GOOG $PID_NVDA

END_TIME=$(date +%s.%N)
ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)

echo "=== Parallel Backtest Completed ==="
echo "Total Parallel Elapsed Time: $ELAPSED seconds"
echo "Individual logs saved to data/logs/*_benchmark.log"
