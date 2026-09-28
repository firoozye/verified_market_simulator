#!/usr/bin/env bash
set -e

eval $(opam env --switch=5.2.0 2>/dev/null || true)

echo "=== Running Coq Proof Checker (coqchk) ==="
mkdir -p data

# Ensure dune build is up to date
dune build simulator/proofs/

# Run coqchk on compiled theory modules
coqchk -o -R _build/default/simulator/proofs proofs proofs.MarketBook proofs.SizeAugmentedQueueProofs proofs.Provenance proofs.Assumptions > data/proof_checker_output.log 2>&1

echo "=== Coq Proof Checker Summary ==="
cat data/proof_checker_output.log | grep -E "(Closed under the global context|Axioms:|queue_rev_list_go_)" || true
echo "Proof checking output written to data/proof_checker_output.log"
