# Refactoring Plan: Size-Augmented Tree for Order Queues

This document outlines the design and implementation steps to replace the $O(n)$ list-based order queue with an $O(\log n)$ size-augmented balanced binary search tree, bridging the performance gap with the native simulator while preserving the formal verification invariants.

## The Verification Challenge
Re-proving the limit order book exchange invariants (such as Volume Conservation) directly on balanced tree rotation and size propagation logic in Coq would require a massive proof engineering effort. To avoid this, we use an **algebraic specification bridge**. We prove the correctness of the matching engine against an abstract queue interface, and prove that our tree implementation is homomorphic to the logical list representation.

## Refactoring Roadmap

```mermaid
graph TD
    A["1. Define Queue Interface (Coq)"] --> B["2. Refactor MarketBook.v to use Interface"]
    B --> C["3. Prove List Homomorphism"]
    C --> D["4. Implement Augmented RB-Tree (OCaml)"]
    D --> E["5. Extract Queue to OCaml RB-Tree"]
    E --> F["6. Build and Benchmark"]
```

### 1. Define the Queue Module Signature (Coq)
In [Models.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/Models.v), we define a module signature `QueueInterface` that abstracts the queue operations:
```coq
Module Type QueueInterface.
  Parameter t : Type -> Type.
  Parameter empty : forall A, t A.
  Parameter enqueue : forall A, Z -> Z -> A -> t A -> t A.
  Parameter cancel : forall A, Z -> Z -> t A -> t A.
  Parameter get_position : forall A, Z -> t A -> Z.
  Parameter to_list : forall A, t A -> list (Z * Z * A).
End QueueInterface.
```

### 2. Refactor Simulator Logic in MarketBook.v
We update [MarketBook.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/MarketBook.v) to use the abstract parameters from `QueueInterface` (e.g. `Queue.cancel` instead of `filter_and_shift`). 

### 3. Establish the Homomorphism Proofs
To retain the existing proofs of exchange invariants without rewrite:
* We define a concrete list implementation of `QueueInterface` (which matches our current `filter_and_shift` logic).
* We prove the **Homomorphism Theorem**: for every operation in `QueueInterface`, its projection via `to_list` is equivalent to the corresponding list operation.
* We rewrite the exchange invariants to apply this homomorphism, projecting the abstract queue to its logical list representation. This allows Coq's solver to reuse all existing list-based induction proofs without changes.

### 4. Implement the Size-Augmented Tree (OCaml)
In the OCaml source, we implement a size-augmented Red-Black tree where each node tracks the cumulative sum of the sizes of its subtrees:
```ocaml
type 'a node =
  | Black
  | Red of int * 'a node * int * int * 'a * 'a node  (* cumulative_size, left, order_id, size, value, right *)
```
We write the $O(\log n)$ lookup, insertion, and deletion algorithms. During balancing (Red-Black rotations), the `cumulative_size` of affected nodes is recalculated locally in $O(1)$ time.

### 5. Configure Extraction
In [Extraction.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/Extraction.v), we map the Coq `QueueInterface` types and operations directly to our optimized OCaml size-augmented tree implementation:
```coq
Extract Constant Queue.t "'a" => "AugmentedTree.t".
Extract Constant Queue.cancel => "AugmentedTree.cancel".
Extract Constant Queue.get_position => "AugmentedTree.get_position".
```
This replaces the verified Coq list representation with the high-performance OCaml tree representation at compile time, guaranteeing $O(\log n)$ execution.
