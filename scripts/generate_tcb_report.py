#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import time


def read_coqchk_axioms(log_path="data/proof_checker_output.log"):
    """Return axioms reported by `coqchk -o`, or None if log is missing."""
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


def read_extraction_directives(extraction_path="simulator/proofs/Extraction.v"):
    """Extract all Extract* directives from Extraction.v for TCB audit transparency."""
    directives = []
    try:
        lines = open(extraction_path).read().splitlines()
    except FileNotFoundError:
        return directives
    buf = []
    for lineno, line in enumerate(lines, 1):
        stripped = line.strip()
        if not buf and stripped.startswith("Extract "):
            buf = [(lineno, stripped)]
            if stripped.endswith("."):
                directives.append({"line": lineno, "directive": stripped})
                buf = []
        elif buf:
            buf.append((lineno, stripped))
            if stripped.endswith("."):
                directives.append(
                    {
                        "line": buf[0][0],
                        "directive": " ".join(part for _, part in buf),
                    }
                )
                buf = []
    return directives


def get_git_commit():
    try:
        res = subprocess.run(
            ["git", "rev-parse", "HEAD"], capture_output=True, text=True, check=True
        )
        return res.stdout.strip()
    except Exception:
        return "unknown"


def generate_tcb_report(output_path="data/tcb_coverage_report.json"):
    os.makedirs(os.path.dirname(output_path), exist_ok=True)
    axioms = read_coqchk_axioms()
    if axioms is None:
        sys.exit(
            "data/proof_checker_output.log not found: "
            "run scripts/run_proof_checker.sh first"
        )

    report = {
        "schema_version": "1.0.0",
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "engine_git_commit": get_git_commit(),
        "trusted_computing_base": {
            "proof_assistant": "Rocq (Coq) 8.19.2 (also checked with Rocq 9.1.1)",
            "compiler_runtime": "OCaml 5.2.0 (Native Multicore GC)",
            "operating_system": "Linux x86_64",
            "hardware_memory_model": "TSO / x86 relaxed memory consistency",
        },
        "formal_verification_coverage": {
            "verified_core_kernel": {
                "proven_theorems": [
                    {
                        "name": "tree_process_message_refines",
                        "coq_module": "TreeRefinement.v",
                        "extracted_function": "TreeBook.tree_process_message",
                        "axioms_used": [],
                        "description": (
                            "One step of the extracted tree engine, abstracted by "
                            "abs_book, equals one step of MarketBook.process_message "
                            "on the abstracted book and returns the same "
                            "queue-position delta, given ValidTreeBook "
                            "and ValidMessage."
                        ),
                    },
                    {
                        "name": "tree_process_message_valid",
                        "coq_module": "TreeRefinement.v",
                        "extracted_function": "TreeBook.tree_process_message",
                        "axioms_used": [],
                        "description": (
                            "ValidTreeBook (ValidBook of the abstracted book, "
                            "tree-queue invariants and level volume = tree size at "
                            "every level) is preserved by every ValidMessage."
                        ),
                    },
                    {
                        "name": "tree_run_from_empty_refines",
                        "coq_module": "TreeRefinement.v",
                        "extracted_function": "TreeBook.tree_process_message",
                        "axioms_used": [],
                        "description": (
                            "Along any trace of valid messages from the empty book, "
                            "the tree engine and list specification end in equivalent "
                            "books and emit identical delta sequences."
                        ),
                    },
                    {
                        "name": "tree_process_message_delta_sound",
                        "coq_module": "TreeRefinement.v",
                        "extracted_function": "TreeBook.tree_process_message",
                        "axioms_used": [],
                        "description": (
                            "For Cancel / Delete / ExecuteVisible on a resolved "
                            "target, the returned delta removes the resolved quantity, "
                            "reports the target's own queue position, and carries "
                            "target price and side (via DeltaSoundness.v)."
                        ),
                    },
                    {
                        "name": "tree_check_valid_message_correct",
                        "coq_module": "ValidMessageDecider.v",
                        "extracted_function": "TreeBook.tree_check_valid_message",
                        "axioms_used": [],
                        "description": (
                            "On a ValidTreeBook, the runtime check returns true iff "
                            "the message satisfies ValidMessage. Used by main.exe "
                            "-audit-valid-messages."
                        ),
                    },
                    {
                        "name": "process_message_valid",
                        "coq_module": "MarketBookProofs.v",
                        "extracted_function": (
                            "none (list spec; extracted only for list benchmark)"
                        ),
                        "axioms_used": [],
                        "description": (
                            "Preservation of ValidBook global level and queue "
                            "invariants across all LOBSTER message types given "
                            "ValidMessage."
                        ),
                    },
                    {
                        "name": "reduce_liquidity_valid",
                        "coq_module": "MarketBookProofs.v",
                        "extracted_function": "none (list specification)",
                        "axioms_used": [],
                        "description": (
                            "Global book structural consistency preservation under "
                            "liquidity reduction operations."
                        ),
                    },
                    {
                        "name": "tree_enqueue_equiv",
                        "coq_module": "SizeAugmentedQueueFIFO.v",
                        "extracted_function": "SizeAugmentedQueue.enqueue",
                        "axioms_used": [],
                        "description": (
                            "Homomorphism between O(log n) Size-Augmented AVL tree "
                            "enqueues and abstract list-based FIFO queues."
                        ),
                    },
                    {
                        "name": "tree_cancel_equiv",
                        "coq_module": "SizeAugmentedQueueFIFO.v",
                        "extracted_function": "SizeAugmentedQueue.cancel",
                        "axioms_used": [],
                        "description": (
                            "Homomorphism of order cancellation and size reduction "
                            "between tree and list models, under ValidQueue and "
                            "(for full removals) remove_qty = resting size."
                        ),
                    },
                    {
                        "name": "tree_init_from_orders_safe",
                        "coq_module": "TotalEngine.v",
                        "extracted_function": (
                            "TotalEngine.tree_safe_process_message "
                            "(via Execution_book.initialize_from_orders)"
                        ),
                        "axioms_used": [],
                        "description": (
                            "Guarded snapshot initialization establishes SafeTreeBook "
                            "(ValidTreeBook /\\ UniqueSide), rejecting invalid or "
                            "duplicate-ID snapshot records."
                        ),
                    },
                    {
                        "name": "tree_safe_run_bounded",
                        "coq_module": "OverflowGuard.v",
                        "extracted_function": "TotalEngine.tree_safe_process_message",
                        "axioms_used": [],
                        "description": (
                            "Guarded step (tree_check_cheap && no_overflow_check) "
                            "preserves BoundedBook across traces, proving the Rocq "
                            "book state stays in [Stdlib.min_int, Stdlib.max_int] "
                            "(intermediate expressions and extraction mappings remain "
                            "in the extraction trust boundary)."
                        ),
                    },
                    {
                        "name": "enqueue_valid_heights",
                        "coq_module": "SizeAugmentedQueueInvariants.v",
                        "extracted_function": (
                            "SizeAugmentedQueue.enqueue / SizeAugmentedQueue.cancel"
                        ),
                        "axioms_used": [],
                        "description": (
                            "Cached AVL height correctness (valid_heights) is "
                            "preserved across enqueue and cancel operations "
                            "(alongside cancel_valid_heights)."
                        ),
                    },
                ],
                "global_axioms_reported_by_coqchk": axioms,
            },
            "extraction_directives": read_extraction_directives(),
            "initialization_assumptions": [
                {
                    "assumption": (
                        "Snapshot initialization runs through "
                        "Market_book.safe_initialize_from_orders / "
                        "safe_initialize_from_messages "
                        "(Execution_book, Replay_runner, queue_labels)"
                    ),
                    "status": "enforced at runtime",
                    "note": (
                        "Returns (t, Models.order) result and rejects non-positive "
                        "prices/sizes, duplicate order IDs, or host-word overflows "
                        "before entering the trace."
                    ),
                },
                {
                    "assumption": (
                        "Host integer semantics on [Stdlib.min_int, Stdlib.max_int]"
                    ),
                    "status": "trusted runtime primitive",
                    "note": (
                        "OCaml +, -, ~- and comparisons agree with Z whenever the "
                        "exact result lies in [Stdlib.min_int, Stdlib.max_int]; "
                        "OverflowGuard.v proves every accepted step keeps the Rocq "
                        "book state (BoundedBook) in range."
                    ),
                },
            ],
            "extraction_bridge_assumptions": [
                {
                    "directive": (
                        "Extract Inductive SizeAugmentedQueue.tree / queue_t, "
                        "TreeBook.tree_level / tree_book => OCaml types"
                    ),
                    "status": "unverified",
                    "note": (
                        "Identifies Coq types with Size_augmented_queue.* and "
                        "Models.price_level / Models.book. No function is "
                        "substituted: the extracted engine is "
                        "TreeBook.tree_process_message calling SizeAugmentedQueue "
                        "itself, refined in TreeRefinement.v."
                    ),
                },
                {
                    "directive": "ValidMessage precondition",
                    "status": "assumed of the input",
                    "note": (
                        "All engine theorems require each message to satisfy "
                        "ValidMessage for the book it is applied to. "
                        "main.exe -audit-valid-messages counts violations with a "
                        "verified decider."
                    ),
                },
                {
                    "directive": (
                        "ExtrOcamlZInt (Z => int) + "
                        "MachineInt.max_int => Stdlib.max_int"
                    ),
                    "status": "bounded by OverflowGuard.v",
                    "note": (
                        "Guarded engine (tree_safe_process_message) enforces "
                        "NoOverflow so the Rocq book state (BoundedBook) stays in "
                        "[Stdlib.min_int, Stdlib.max_int]; intermediate "
                        "expressions and unguarded process_message_unchecked "
                        "remain in the trust boundary."
                    ),
                },
            ],
            "strategy_a_extracted_mappings": [
                {
                    "coq_type": "OrderMap / PriceMap",
                    "ocaml_native_type": "Map.Make(Int)",
                    "rationale": (
                        "Delegates map operations to OCaml stdlib Map (AVL "
                        "trees), bypassing Peano-nat heights in FMapAVL. Adds "
                        "OCaml Map to the TCB."
                    ),
                },
                {
                    "coq_type": (
                        "SizeAugmentedQueue.OrderMap (id_to_seq, via seq_map)"
                    ),
                    "ocaml_native_type": "Int_map = Map.Make(Int)",
                    "rationale": (
                        "Replaces extracted Coq FMapAVL for the per-level "
                        "identifier index (~4.8x faster per operation). Same "
                        "trust assumption as book-level maps."
                    ),
                },
                {
                    "coq_type": "Z.max / Z.min",
                    "ocaml_native_type": "Int.max / Int.min",
                    "rationale": (
                        "Monomorphic integer max/min instead of polymorphic "
                        "Stdlib.max (which calls generic comparison)."
                    ),
                },
                {
                    "coq_type": "Z.compare / Pos.compare",
                    "ocaml_native_type": "Primitive int (0 / -1 / 1)",
                    "rationale": (
                        "Eliminates heap-allocated Coq comparison constructors in "
                        "favor of unboxed 63-bit machine comparisons."
                    ),
                },
                {
                    "coq_type": "List.rev / List.app / List.map",
                    "ocaml_native_type": "List.rev / List.append / List.map",
                    "rationale": "Uses OCaml tail-recursive native list operations.",
                },
            ],
        },
        "unverified_imperative_shell": [
            {
                "component": "Binary Preprocessor & Reader",
                "file": "src/binary_format/",
                "reason_unverified": (
                    "High-speed mmap byte-level parsing; validated via empirical "
                    "snapshot diffing."
                ),
            },
            {
                "component": "IPC Strategy Bridge",
                "file": "simulator/lib/engine/execution_book.ml",
                "reason_unverified": (
                    "Stdio / JSON RPC streaming to external strategy processes."
                ),
            },
            {
                "component": "Same-Process Parallel Domain Mailbox",
                "file": "simulator/bin/decoupled_multicore_runner.ml",
                "reason_unverified": (
                    "Pure-OCaml zero-alloc Float.Array.t / Atomic.t 3-slot mailbox "
                    "for parallel replay across OCaml 5 domains (shared STW minor GC)."
                ),
            },
        ],
    }

    with open(output_path, "w") as f:
        json.dump(report, f, indent=2)

    print(f"Successfully generated TCB coverage report at {output_path}")


if __name__ == "__main__":
    generate_tcb_report()
