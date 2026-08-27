# Implementation Plan: High-Performance VMS Optimizations with Formal Verification

This document outlines the roadmap for optimizing the execution speed of the Verified Market Simulator (VMS) while maintaining the integrity of our formal mathematical proofs in Rocq.

---

## 1. The Strategy: Refinement Verification

To optimize code without breaking proofs, we use a **refinement methodology**:
1. We define an **Abstract Specification** in Rocq (which is mathematically simple and easy to verify).
2. We write the **Optimized Implementation** in OCaml (using flat arrays, pre-allocated pools, etc.).
3. We prove a **Refinement Theorem** in Rocq: showing that the optimized implementation behaves identically to the abstract specification under all inputs.
4. Any safety invariants proven for the abstract specification automatically hold for the optimized code.

---

## 2. Phase 1: Fixed-Point Arithmetic and Unboxing (Zero-Allocation)

### Objective
Eliminate heap allocation pauses (GC jitter) on the critical path by avoiding boxed floating-point numbers.

### Actions
* **Fixed-Point Conversion**: Represent all monetary values (prices, spreads) and volumes as integer types. For instance, represent USD prices as integers where 1 unit = $10^{-4}$ USD.
* **Float Unboxing**: For statistics that require floats (like rolling variance), define float-only records using the `[@@unboxed]` annotation, which instructs the compiler to store the float value directly without allocating a heap block.
* **Verification Impact**:
  * Integer-based arithmetic simplifies Rocq proofs because we can use Coq's native `ZArith` and `Lia` integer solvers directly, avoiding the need for complex floating-point axiomatic libraries.

---

## 3. Phase 2: Flat Array Book Representation (L1/L2 Cache Locality)

### Objective
Replace pointer-heavy tree-based books with contiguous memory buffers to maximize L1/L2 cache hits.

### Actions
* **Circular Book Buffer**: Since prices in a limit order book fluctuate around the current mid-price within a bounded tick range, represent the book depth as a flat, pre-allocated array of size $2N$ (where $N$ is the number of ticks from the mid-price).
* **Updates**: Price updates write directly to the index offset, achieving $O(1)$ operations with zero allocation.
* **Verification Impact**:
  * In Rocq, model the flat array as a functional vector or map with bounded keys.
  * Prove a refinement mapping showing that array updates correspond to the abstract insert and delete operations on the order book.

---

## 4. Phase 3: Hardware Thread Pinning (CPU Affinity)

### Objective
Prevent the operating system scheduler from shifting OCaml domains across different CPU cores, keeping the L1/L2 caches warm.

### Actions
* **C Bindings**: Use OCaml's foreign function interface (CTypes or native C wrapper) to call the Linux kernel function `pthread_setaffinity_np`.
* **Domain Startup**: When spawning parallel ticker domains in `coordinator.ml`, invoke the affinity binding to pin each domain to a dedicated physical CPU core (e.g., Domain 1 to Core 2, Domain 2 to Core 4).
* **Verification Impact**:
  * **Zero Impact**: Thread affinity is an initialization-level concern. Because it does not modify the execution semantics of the trading strategy or risk gate, the Rocq proofs remain 100% valid.

---

## 5. Phase 4: Flambda 2 Compiler Optimizations

### Objective
Leverage OCaml’s Flambda 2 compiler backend to automate inlining and allocation reduction.

### Actions
* **Switch Setup**: Compile using an OPAM switch configured with Flambda 2 (e.g., `ocaml-option-flambda`).
* **Inlining**: Annotate high-frequency functions (like `check_order_size` and pricing helpers) with `[@@inline always]`.
* **Verification Impact**:
  * **Zero Impact**: Flambda 2 compiles source-level semantics into optimized assembly. Since formal verification is performed at the source semantics level (Rocq), and the compiler guarantees semantic preservation, the proofs remain valid.
