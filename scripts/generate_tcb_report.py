#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import time

def get_git_commit():
    try:
        res = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True, check=True)
        return res.stdout.strip()
    except Exception:
        return "unknown"

def generate_tcb_report(output_path="data/tcb_coverage_report.json"):
    os.makedirs(os.path.dirname(output_path), exist_ok=True)
    
    report = {
        "schema_version": "1.0.0",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "engine_git_commit": get_git_commit(),
        "trusted_computing_base": {
            "proof_assistant": "Rocq (Coq) 8.19.2",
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
                        "axioms_used": [
                            "queue_rev_list_go_update_size (admitted structural tree sub-lemma)",
                            "queue_rev_list_go_delete (admitted structural tree sub-lemma)"
                        ],
                        "description": "Homomorphism of order cancellation and size reduction between tree and list models."
                    }
                ],
                "admitted_sub_lemmas": [
                    "proofs.SizeAugmentedQueueProofs.queue_rev_list_go_update_size",
                    "proofs.SizeAugmentedQueueProofs.queue_rev_list_go_delete"
                ]
            },
            "strategy_a_extracted_mappings": [
                {
                    "coq_type": "OrderMap / PriceMap",
                    "ocaml_native_type": "Map.Make(Int)",
                    "rationale": "Delegates map lookups directly to standard library red-black trees, bypassing Peano nat allocations."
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
