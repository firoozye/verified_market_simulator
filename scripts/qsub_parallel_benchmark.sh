#!/bin/bash
# SGE submission script for UCL CS HPC Cluster (using qsub task array)
#$ -N verified_backtests
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -S /bin/bash
#$ -wd /home/firoozye/cluster_storage_active/dev/verified_market_simulator
#$ -o data/logs/qsub_backtest_$TASK_ID.log
#$ -e data/logs/qsub_backtest_$TASK_ID.err

# Define our list of 5 tickers corresponding to Task IDs 1 to 5
TICKERS=(AAPL META ORCL GOOG NVDA)
TICKER=${TICKERS[$((SGE_TASK_ID-1))]}

echo "=== SGE Array Task $SGE_TASK_ID: Starting Backtest for $TICKER ==="
echo "Date: March 2, 2026"
echo "Running on Host: $(hostname)"

START_TIME=$(date +%s.%N)

# Execute native runner for the selected ticker
_build/default/simulator/bin/mean_reversion_runner.exe data/$TICKER/${TICKER}_2026-03-02.tvms -latency-us 5

END_TIME=$(date +%s.%N)
ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)

echo "=== SGE Array Task $SGE_TASK_ID Completed ==="
echo "Elapsed Time for $TICKER: $ELAPSED seconds"
