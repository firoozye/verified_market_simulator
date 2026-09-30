#!/bin/bash
#$ -S /bin/bash
#$ -N vms_parallel_5tickers
#$ -wd /SAN/intelsys/ABO_Research/dev/verified_market_simulator
#$ -o data/logs/qsub_parallel.stdout
#$ -e data/logs/qsub_parallel.stderr
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -l h_rt=01:00:00

export PATH="$PATH:/share/apps/squashfs-tools/bin"
mkdir -p data/logs

echo "=== Verified Market Simulator Multi-Core Parallel HPC Benchmark ==="
echo "Date: $(date -u)"
echo "Host Node: $(hostname)"
echo "CPU Specs:"
lscpu | grep -iE 'Model name|CPU\(s\)|Thread|Core|Socket|MHz'
echo "=================================================================="

echo "Launching 5 parallel ticker backtests inside Singularity container..."
START_TIME=$(date +%s.%N)

singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/mean_reversion_runner.exe data/AAPL/AAPL_2026-03-02.tvms -latency-us 5 > data/logs/hpc_aapl.log 2>&1 &
PID_AAPL=$!

singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/mean_reversion_runner.exe data/META/META_2026-03-02.tvms -latency-us 5 > data/logs/hpc_meta.log 2>&1 &
PID_META=$!

singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/mean_reversion_runner.exe data/ORCL/ORCL_2026-03-02.tvms -latency-us 5 > data/logs/hpc_orcl.log 2>&1 &
PID_ORCL=$!

singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/mean_reversion_runner.exe data/GOOG/GOOG_2026-03-02.tvms -latency-us 5 > data/logs/hpc_goog.log 2>&1 &
PID_GOOG=$!

singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/mean_reversion_runner.exe data/NVDA/NVDA_2026-03-02.tvms -latency-us 5 > data/logs/hpc_nvda.log 2>&1 &
PID_NVDA=$!

wait $PID_AAPL $PID_META $PID_ORCL $PID_GOOG $PID_NVDA

END_TIME=$(date +%s.%N)
ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)

echo "=== Parallel HPC Backtest Completed ==="
echo "Total Parallel Elapsed Time: $ELAPSED seconds"
