#!/usr/bin/env bash
set -e

eval $(opam env --switch=5.2.0 2>/dev/null || true)

echo "========================================================================="
echo "       VERIFIED MARKET SIMULATOR (VMS) — END-TO-END DEMO SUITE           "
echo "========================================================================="
echo ""

# Find sample LOBSTER raw CSV files
MSG_CSV="data/AAPL/AAPL_2025-03-03_24900000_57900000_message_20.csv"
OB_CSV="data/AAPL/AAPL_2025-03-03_24900000_57900000_orderbook_20.csv"
OUT_BIN="data/demo_output.bin"

if [ ! -f "$MSG_CSV" ]; then
    echo "Sample data not found at $MSG_CSV. Using fallback test files..."
    MSG_CSV=$(find data/ -name "*message*.csv" | head -n 1)
    OB_CSV=$(find data/ -name "*orderbook*.csv" | head -n 1)
fi

echo "Step 1: Compiling Native OCaml Engine & Preprocessor..."
dune build simulator/bin/preprocess.exe simulator/bin/main.exe

echo "Step 2: Preprocessing Raw LOBSTER Feed via Native OCaml Preprocessor..."
./_build/default/simulator/bin/preprocess.exe "$MSG_CSV" "$OB_CSV" "$OUT_BIN" -canonical-out "data/demo_canonical_events.jsonl" -canonical-limit 1000

echo "Step 3: Running Pure Formally Verified Matching Engine..."
./_build/default/simulator/bin/main.exe "$OUT_BIN" -strategy "python3 scripts/dummy_strategy.py"

echo "Step 4: Generating Machine-Readable TCB Coverage Manifest..."
python3 scripts/generate_tcb_report.py

echo "Step 5: Verifying Coq Proof Checker Logs..."
./scripts/run_proof_checker.sh

echo ""
echo "========================================================================="
echo "                     END-TO-END DEMO SUCCESSFUL!                         "
echo "========================================================================="
echo "Generated Audit & Verification Artifacts:"
echo " - Dense Binary File:    $OUT_BIN"
echo " - Canonical Audit Log:  data/demo_canonical_events.jsonl"
echo " - Snapshot EOD CSV:     data/ocaml_test_book.csv"
echo " - Data Quality Report:  data/quality_report.json"
echo " - Replay Manifest:      data/replay_manifest.json"
echo " - TCB Coverage Report:  data/tcb_coverage_report.json"
echo " - Proof Checker Output: data/proof_checker_output.log"
echo "========================================================================="
