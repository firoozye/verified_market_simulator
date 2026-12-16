#!/bin/bash
# Submit repeated runs of scripts/qsub_engine_comparison.sh, each waiting for the previous one
# (-hold_jid) so no two runs share the pinned core. Each run writes its own log,
# data/logs/qsub_engine_comparison_run<N>.stdout.
#
# Usage (on an SGE login node, from the checkout's /SAN path):
#   bash scripts/submit_engine_comparison_runs.sh 2 3      # submits runs 2 and 3
# Afterwards, pool all runs:
#   python scripts/parse_engine_comparison_log.py data/logs/qsub_engine_comparison_run*.stdout
set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || { echo "usage: $0 <run number>..." >&2; exit 1; }

COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
prev=""
for i in "$@"; do
  if [ -e "data/logs/qsub_engine_comparison_run$i.stdout" ]; then
    echo "run $i already has a log; skipping" >&2
    continue
  fi
  prev=$(qsub -terse ${prev:+-hold_jid $prev} \
       -o "data/logs/qsub_engine_comparison_run$i.stdout" \
       -e "data/logs/qsub_engine_comparison_run$i.stderr" \
       -v ENGINE_CMP_COMMIT="$COMMIT" scripts/qsub_engine_comparison.sh)
  echo "run $i: job $prev"
done
