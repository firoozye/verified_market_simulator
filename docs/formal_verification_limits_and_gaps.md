# Formal Verification Scope, Limits, and Gaps

This document defines the formal verification boundaries of the market simulator, details the technical gaps in verifying concurrent and system-level I/O code, and outlines the current state of academic research in these domains.

---

## 1. Current Verification Scope

The formally verified component of the simulator is the sequential matching engine kernel.

* **Specification**: [MarketBook.v](../simulator/proofs/MarketBook.v) defines the engine over plain list queues and proves its invariants (`process_message_valid`: `ValidBook` is preserved by every `ValidMessage`).
* **Extracted engine**: [TreeBook.v](../simulator/proofs/TreeBook.v) defines the same engine over size-augmented tree queues. This is what [Extraction.v](../simulator/proofs/Extraction.v) extracts to OCaml:
  ```ocaml
  val tree_process_message : book -> message -> book * queue_position_delta
  ```
* **Refinement**: [TreeRefinement.v](../simulator/proofs/TreeRefinement.v) proves that the tree engine refines the list specification: one step (`tree_process_message_refines`), invariant preservation (`tree_process_message_valid`), and whole runs from the empty book (`tree_run_from_empty_refines`: same final book up to map equality, same delta sequence).
* **Delta soundness**: [DeltaSoundness.v](../simulator/proofs/DeltaSoundness.v) proves that a reduction's delta removes exactly the resolved quantity and reports the target's own queue position; `tree_process_message_delta_sound` transfers this to the extracted engine.

All of these theorems assume every message satisfies `ValidMessage` for the book it is applied to. Nothing is proved about the book after a message that violates it.

What extraction still trusts: the mapping of `Z` to OCaml `int`, of `OrderMap` / `PriceMap` to OCaml `Map`, and the identification of the queue and book record types with their OCaml declarations. No queue operation is substituted at extraction time.

---

## 2. Gaps in Parallel Code Verification

To process years of tick history in parallel, we use a distributed or multicore coordinator. We cannot verify this parallel coordinator using either of our primary formal verification methods:

### Why Coq Extraction Cannot Verify Concurrency
Coq's logic is based on the Calculus of Inductive Constructions (CIC), which is a purely functional, deterministic theory. 
* **Lacks Concurrency Primitives**: Coq has no native concept of threads, domains, shared memory, locks, or message passing.
* **Non-Determinism**: Parallel execution is inherently non-deterministic due to thread interleavings, OS scheduling, and hardware memory models. Because Coq functions must be proven terminating and deterministic, it is mathematically impossible to write native parallel OCaml code (e.g. using `Domain.spawn`) inside Coq and extract it.

### Why `coq-of-ocaml` Cannot Verify Concurrency
`coq-of-ocaml` translates OCaml source code into equivalent Coq definitions.
* **Translates the Functional Subset**: It is highly successful at translating pure OCaml structures, records, and monadic state updates into Coq.
* **Functor & Runtime Limits**: It cannot translate OCaml 5 multicore primitives (`Domain`, `Domainslib`, or mutexes) because Coq has no operational semantics to model parallel memory states. A translated parallel OCaml function would fail to compile in Coq or would be stripped of its concurrent behavior, rendering any proofs about it meaningless.

---

## 3. Academic Frontiers: Concurrency Verification (Iris)

Verifying parallel code is an active area of academic research. The current state-of-the-art framework for this is **Iris**:

* **What is Iris?**: Iris is a software framework implemented inside Coq for reasoning about concurrent separation logic (CSL).
* **Heap Ownership**: It allows developers to prove properties of concurrent programs by defining "ownership" of memory. It proves that even if multiple threads access the heap, they do so in a race-free, safe manner.
* **OCaml 5 Integration**: Academic projects (such as *Melocoton*) are currently attempting to link OCaml 5's algebraic effect handlers and domains to Iris to prove the correctness of low-level concurrency libraries.
* **Impracticality for Production**: Implementing Iris proofs is extremely difficult. A simple lock-free queue or a basic thread-pool coordinator requires hundreds of lines of complex separation logic proofs and years of PhD-level engineering. Applying Iris to verify a parallel backtest coordinator is currently not commercially or practically viable.

---

## 4. System I/O and Side-Effects Verification Challenges

Similarly, the system-level I/O operations performed by the coordinator (reading LOBSTER CSV files, memory-mapping binaries, and writing output CSVs) cannot be verified easily.

* **Side-Effects and State**: In pure functional programming, I/O is a side-effect. In Coq, we can model I/O using a state monad (which simulates the file system as a list of files), but this is only a simulation.
* **Environment Divergence**: We cannot prove that the OCaml runtime will not encounter real-world operating system failures, such as disk full errors, socket drops, permission denials, or page faults during memory-mapping.
* **Verification ROI**: Verifying system I/O requires a formal model of the operating system kernel and POSIX standards inside Coq. The engineering effort required to verify a file writer is massive, whereas the risk of logical bugs in a file writer is very low.

---

## 5. Pragmatic Quality Assurance Strategy

Because of these gaps, we divide the simulator into two layers:

1. **Formal Verification (Rocq)**: Applied strictly to the state-transition rules of the matching engine kernel ([MarketBook.v](../simulator/proofs/MarketBook.v) specification, [TreeBook.v](../simulator/proofs/TreeBook.v) extracted engine), where matching rules are complex and bugs are easy to miss.
2. **Rigorous Automated Testing (OCaml)**: Applied to the parallel coordinator, file streaming, slippage metrics, and I/O logic. We use integration test suites to check that the strides are sliced, executed, and stitched together correctly without needing formal proofs.
