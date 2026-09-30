#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import time


def read_coqchk_axioms(log_path="data/proof_checker_output.log"):
    """Return the list of axioms reported by `coqchk -o`, or None if the log is missing."""
    try:
        lines = open(log_path).read().splitlines()
    except FileNotFoundError:
        return None
    axioms, in_axioms = [], False
    for line in lines:
        if line.startswith("* Axioms:"):
            if "<none>" in line:
                return []
            in_axioms = True
            continue
        if in_axioms:
            if line.startswith("* "):
                break
            if line.strip():
                axioms.append(line.strip())
    return axioms

def get_git_commit():
    try:
        res = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True, check=True)
        return res.stdout.strip()
    except Exception:
        return "unknown"

def generate_tcb_report(output_path="data/tcb_coverage_report.json"):
    os.makedirs(os.path.dirname(output_path), exist_ok=True)
    axioms = read_coqchk_axioms()
    if axioms is None:
        sys.exit("data/proof_checker_output.log not found: run scripts/run_proof_checker.sh first")
    
    report = {
        "schema_version": "1.0.0",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "engine_git_commit": get_git_commit(),
        "trusted_computing_base": {
            "proof_assistant": "Rocq (Coq) 8.19.2 (also checked with Rocq 9.1.1)",
            "compiler_runtime": "OCaml 5.2.0 (Native Multicore GC)",
            "operating_system": "Linux x86_64",
            "hardware_memory_model": "TSO / x86 relaxed memory consistency"
        },
        "formal_verification_coverage": {
            "verified_core_kernel": {
                "proven_theorems": [
                    {
                        "name": "process_message_valid",
                        "coq_module": "MarketBook.v",
                        "extracted_function": "MarketBook.process_message",
                        "axioms_used": [],
                        "description": "Preservation of ValidBook global level and queue invariants across all LOBSTER message types (Submit, Cancel, Delete, ExecuteVisible, ExecuteHidden) given ValidMessage."
                    },
                    {
                        "name": "reduce_liquidity_valid",
                        "coq_module": "MarketBook.v",
                        "extracted_function": "MarketBook.reduce_liquidity",
                        "axioms_used": [],
                        "description": "Global book structural consistency preservation under liquidity reduction operations."
                    },
                    {
                        "name": "tree_enqueue_equiv",
                        "coq_module": "SizeAugmentedQueueProofs.v",
                        "extracted_function": "SizeAugmentedQueue.enqueue",
                        "axioms_used": [],
                        "description": "Homomorphism between O(log n) Size-Augmented AVL tree enqueues and abstract list-based FIFO queues."
                    },
                    {
                        "name": "tree_cancel_equiv",
                        "coq_module": "SizeAugmentedQueueProofs.v",
                        "extracted_function": "SizeAugmentedQueue.cancel",
                        "axioms_used": [],
                        "description": "Homomorphism of order cancellation and size reduction between tree and list models, under ValidQueue and (for full removals) remove_qty = resting size."
                    }
                ],
                "global_axioms_reported_by_coqchk": axioms
            },
            "extraction_bridge_assumptions": [
                {
                    "directive": "Extract Constant MarketBook.enqueue / MarketBook.cancel_queue => Size_augmented_queue.*",
                    "status": "unverified",
                    "note": "process_message_valid is proved over the list queue; the extracted engine substitutes the tree queue. tree_enqueue_equiv / tree_cancel_equiv justify each step, but no end-to-end theorem covers the extracted process_message."
                },
                {
                    "directive": "ExtrOcamlZInt (Z => int)",
                    "status": "unverified",
                    "note": "Proofs are over unbounded Z; extracted code uses 63-bit OCaml int (wraps modulo 2^63)."
                }
            ],
            "strategy_a_extracted_mappings": [
                {
                    "coq_type": "OrderMap / PriceMap",
                    "ocaml_native_type": "Map.Make(Int)",
                    "rationale": "Delegates map operations to OCaml stdlib Map (AVL trees), bypassing Peano-nat heights in FMapAVL. Adds OCaml Map to the TCB."
                },
                {
                    "coq_type": "SizeAugmentedQueue.OrderMap (per-level id_to_seq, via seq_map)",
                    "ocaml_native_type": "Int_map = Map.Make(Int)",
                    "rationale": "Replaces extracted Coq FMapAVL for the per-level identifier index (about 4.8x faster per operation). Same trust assumption as the book-level maps."
                },
                {
                    "coq_type": "Z.max / Z.min",
                    "ocaml_native_type": "Int.max / Int.min",
                    "rationale": "Monomorphic integer max/min instead of polymorphic Stdlib.max (which calls generic comparison)."
                },
                {
                    "coq_type": "Z.compare / Pos.compare",
                    "ocaml_native_type": "Primitive int (0 / -1 / 1)",
                    "rationale": "Eliminates heap-allocated Coq comparison constructors in favor of unboxed 63-bit machine comparisons."
                },
                {
                    "coq_type": "List.rev / List.app / List.map",
                    "ocaml_native_type": "List.rev / List.append / List.map",
                    "rationale": "Uses OCaml tail-recursive native list operations."
                }
            ]
        },
        "unverified_imperative_shell": [
            {
                "component": "Binary Preprocessor & Reader",
                "file": "src/binary_format/",
                "reason_unverified": "High-speed memory-mapped I/O byte-level parsing; validated via empirical snapshot diffing."
            },
            {
                "component": "IPC Strategy Bridge",
                "file": "simulator/lib/execution_book.ml",
                "reason_unverified": "Stdio / JSON RPC streaming to external strategy processes."
            },
            {
                "component": "Multicore Atomic Orchestration",
                "file": "simulator/lib/decoupled_multicore_runner.ml",
                "reason_unverified": "Lock-free shared state updates via OCaml 5 Atomic.t pointer swaps."
            }
        ]
    }

    with open(output_path, "w") as f:
        json.dump(report, f, indent=2)
    
    print(f"Successfully generated TCB coverage report at {output_path}")

if __name__ == "__main__":
    generate_tcb_report()
