#!/bin/bash
# SGE submission script for UCL CS HPC Cluster (using qsub task array)
#$ -N backtest_strides
#$ -o data/output/stride_$TASK_ID.log
#$ -e data/output/stride_$TASK_ID.err
#$ -l h_rt=04:00:00
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -S /bin/bash
#$ -wd /home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator

# Run OCaml simulator stride
_build/default/simulator/bin/main.exe data/aapl_output.bin \
  -stride-index $SGE_TASK_ID \
  -stride-count 5 \
  -warmup-seconds 300 \
  -stride-out data/output/stride_$SGE_TASK_ID.json 
