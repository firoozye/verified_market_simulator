#!/bin/bash
#$ -S /bin/bash
#$ -N vms_single_core
#$ -wd /SAN/intelsys/ABO_Research/dev/verified_market_simulator
#$ -o data/logs/qsub_single_core.stdout
#$ -e data/logs/qsub_single_core.stderr
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -l h_rt=01:00:00

export PATH="$PATH:/share/apps/squashfs-tools/bin"
mkdir -p data/logs

echo "=== Verified Market Simulator Single-Core HPC Benchmark ==="
echo "Date: $(date -u)"
echo "Host Node: $(hostname)"
echo "CPU Specs:"
lscpu | grep -iE 'Model name|CPU\(s\)|Thread|Core|Socket|MHz'
echo "=========================================================="

echo "Starting Single-Core Benchmark inside Singularity container..."
TIMEFORMAT="Real: %Es | User: %Us | Sys: %Ss"
time singularity exec -B /SAN:/SAN docker://ubuntu:22.04 _build/default/simulator/bin/main.exe data/output_dense.bin
