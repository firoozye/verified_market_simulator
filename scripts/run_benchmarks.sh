#!/usr/bin/env bash
set -e

eval $(opam env --switch=5.2.0 2>/dev/null || true)

mkdir -p data/logs

echo "=== Running Verified Market Simulator Empirical Benchmarks ==="
echo "Date: $(date -u)"
echo "Host: $(uname -a)"
echo "CPU: $(lscpu | grep 'Model name' | head -n 1 | cut -d':' -f2 | xargs || echo 'Linux x86_64')"

OUT_LOG="data/logs/benchmark_run.log"
rm -f "$OUT_LOG"

# Build engine binaries
dune build simulator/bin/main.exe

echo "--- Run 1: Level 0 Stream Benchmark (AAPL_2026-08-03_24900000_57900000_message_0.csv) ---" | tee -a "$OUT_LOG"
if [ -f "data/output_dense.bin" ]; then
    TIMEFORMAT="Real: %Es | User: %Us | Sys: %Ss"
    time dune exec simulator/bin/main.exe -- data/output_dense.bin 2>&1 | tee -a "$OUT_LOG"
else
    echo "data/output_dense.bin not found. Preprocessing dataset..." | tee -a "$OUT_LOG"
    /home/firoozye/cluster_storage_active/anaconda3/envs/mome_env/bin/python -m src.preprocessor.main /home/firoozye/dev/vms-plus/data/AAPL_2026-08-02_2026-08-09_0/AAPL_2026-08-03_24900000_57900000_message_0.csv none data/output_dense.bin
    TIMEFORMAT="Real: %Es | User: %Us | Sys: %Ss"
    time dune exec simulator/bin/main.exe -- data/output_dense.bin 2>&1 | tee -a "$OUT_LOG"
fi

echo "=== Benchmark Run Completed Successfully ===" | tee -a "$OUT_LOG"
