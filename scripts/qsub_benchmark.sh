#!/bin/bash
#$ -S /bin/bash
#$ -N vms_benchmark
#$ -wd /SAN/intelsys/ABO_Research/dev/verified_market_simulator
#$ -o data/logs/qsub_benchmark.stdout
#$ -e data/logs/qsub_benchmark.stderr
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -l h_rt=01:00:00

# Add cluster squashfs-tools to PATH so Singularity can build/run images
export PATH="$PATH:/share/apps/squashfs-tools/bin"

echo "=== Cluster Node System Info ==="
lscpu | grep -iE 'model name|thread|core|socket|cpu\(s\)'
echo "================================"

echo "Starting parallel backtester inside Singularity container..."
singularity exec -B /SAN:/SAN docker://ubuntu:22.04 /SAN/intelsys/ABO_Research/dev/verified_market_simulator/_build/default/simulator/bin/multiticker_parallel_runner.exe \
  /SAN/intelsys/ABO_Research/dev/verified_market_simulator/data/AAPL/AAPL_2026-03-02.tvms \
  /SAN/intelsys/ABO_Research/dev/verified_market_simulator/data/AAPL/AAPL_2026-03-03.tvms \
  /SAN/intelsys/ABO_Research/dev/verified_market_simulator/data/AAPL/AAPL_2026-03-04.tvms \
  /SAN/intelsys/ABO_Research/dev/verified_market_simulator/data/AAPL/AAPL_2026-03-05.tvms \
  /SAN/intelsys/ABO_Research/dev/verified_market_simulator/data/AAPL/AAPL_2026-03-06.tvms \
  -latency-us 5
