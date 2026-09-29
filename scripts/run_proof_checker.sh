#!/usr/bin/env bash
set -euo pipefail

eval $(opam env --switch=5.2.0 2>/dev/null || true)

echo "=== Running Coq Proof Checker (coqchk) ==="
mkdir -p data

# Ensure dune build is up to date
dune build simulator/proofs/

# Kernel-check the compiled theories and print the global context summary (-o).
coqchk -o -R _build/default/simulator/proofs proofs \
  proofs.MarketBook proofs.SizeAugmentedQueueProofs proofs.Provenance proofs.Assumptions \
  > data/proof_checker_output.log 2>&1

echo "=== Coq Proof Checker Summary ==="
sed -n '/CONTEXT SUMMARY/,$p' data/proof_checker_output.log

# Fail the build if any axiom (including Admitted lemmas) is present.
if ! grep -q '^\* Axioms: <none>' data/proof_checker_output.log; then
  echo "ERROR: proof development relies on axioms / admitted lemmas (see above)." >&2
  exit 1
fi
echo "OK: no axioms, no admitted lemmas."
