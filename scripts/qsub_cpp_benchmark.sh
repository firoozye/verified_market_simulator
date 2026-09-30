#!/bin/bash
#$ -S /bin/bash
#$ -N vms_cpp_baseline
#$ -wd /SAN/intelsys/ABO_Research/dev/verified_market_simulator
#$ -o data/logs/qsub_cpp_baseline.stdout
#$ -e data/logs/qsub_cpp_baseline.stderr
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -l h_rt=01:00:00

export PATH="$PATH:/share/apps/squashfs-tools/bin"
mkdir -p data/logs

echo "=== Reference C++20 Engine HPC Benchmark ==="
echo "Date: $(date -u)"
echo "Host Node: $(hostname)"
echo "CPU Specs:"
lscpu | grep -iE 'Model name|CPU\(s\)|Thread|Core|Socket|MHz'
echo "=========================================="

echo "Starting C++ Baseline Benchmark inside Singularity container..."
TIMEFORMAT="Real: %Es | User: %Us | Sys: %Ss"
time singularity exec -B /SAN:/SAN docker://ubuntu:22.04 ./tools/cpp_baseline/cpp_matching_engine data/output_dense.bin
