# Formal Verification Plan: Size-Augmented AVL Tree in Coq

This document outlines the theoretical design, representation, invariant definitions, and proof roadmap required to formally verify a size-augmented AVL tree directly in Coq.

---

## 1. Inductive Representation in Coq

To verify the tree in Coq, we define the tree structure as an inductive datatype where each node explicitly stores its height and prefix-sum size metadata alongside the order key and payload.

```coq
Require Import Coq.ZArith.ZArith.
Require Import Coq.Lists.List.

Inductive tree (A : Type) : Type :=
  | Leaf
  | Node : Z ->       (* Height *)
           Z ->       (* Sort Key (Sequence Number) *)
           Z ->       (* Order ID *)
           Z ->       (* Order Size *)
           Z ->       (* Cumulative Sum of Subtree Sizes *)
           tree A ->  (* Left Subtree *)
           tree A ->  (* Right Subtree *)
           tree A.
```

---

## 2. Structural and Algebraic Invariants

To prove the correctness of tree transformations (rotations, insertions, deletions), we define three core invariants as inductive predicates in Coq.

### Height Invariant
Proves that the stored height at each node matches the physical depth of its subtrees:
```coq
Fixpoint height {A} (t : tree A) : Z :=
  match t with
  | Leaf _ => 0
  | Node _ h _ _ _ _ _ _ => h
  end.

Inductive ValidHeight {A} : tree A -> Prop :=
  | VH_Leaf : ValidHeight (Leaf A)
  | VH_Node : forall h k oid sz sum l r,
      ValidHeight l ->
      ValidHeight r ->
      h = (1 + Z.max (height l) (height r))%Z ->
      ValidHeight (Node A h k oid sz sum l r).
```

### AVL Balance Invariant
Proves that the height difference between the left and right subtrees of any node is at most 1:
```coq
Inductive Balanced {A} : tree A -> Prop :=
  | B_Leaf : Balanced (Leaf A)
  | B_Node : forall h k oid sz sum l r,
      Balanced l ->
      Balanced r ->
      Z.abs (height l - height r) <= 1 ->
      Balanced (Node A h k oid sz sum l r).
```

### Size-Sum Invariant
Proves that the stored cumulative size matches the sum of the node's size and its children's cumulative sizes:
```coq
Fixpoint cumulative_size {A} (t : tree A) : Z :=
  match t with
  | Leaf _ => 0
  | Node _ _ _ _ _ sum _ _ => sum
  end.

Inductive ValidSize {A} : tree A -> Prop :=
  | VS_Leaf : ValidSize (Leaf A)
  | VS_Node : forall h k oid sz sum l r,
      ValidSize l ->
      ValidSize r ->
      sum = (sz + cumulative_size l + cumulative_size r)%Z ->
      ValidSize (Node A h k oid sz sum l r).
```

---

## 3. Operations & Rotation Correctness

We must define the AVL tree rotations (Single Left, Single Right, Double Left, Double Right) and prove that they preserve all invariants.

### Example: Single Left Rotation (Right-Right Case)
```coq
Definition rotate_left {A} (k oid sz sum l r : tree A) : tree A :=
  match r with
  | Node _ _ rk roid rsz rsum rl rr =>
      let new_left_sum := (sz + cumulative_size l + cumulative_size rl)%Z in
      let new_left_height := (1 + Z.max (height l) (height rl))%Z in
      let new_left := Node A new_left_height k oid sz new_left_sum l rl in
      let new_parent_height := (1 + Z.max (height new_left) (height rr))%Z in
      let new_parent_sum := (rsz + cumulative_size new_left + cumulative_size rr)%Z in
      Node A new_parent_height rk roid rsz new_parent_sum new_left rr
  | _ => Leaf A (* Impossible case for a balanced tree *)
  end.
```

### Rotation Invariant Theorems
For each rotation function, we must prove:
```coq
Theorem rotate_left_preserves_height {A} : forall (k oid sz sum : Z) (l r : tree A),
  ValidHeight l -> ValidHeight r -> ValidHeight (rotate_left k oid sz sum l r).

Theorem rotate_left_preserves_size {A} : forall (k oid sz sum : Z) (l r : tree A),
  ValidSize l -> ValidSize r -> ValidSize (rotate_left k oid sz sum l r).
```

---

## 4. The Homomorphism Bridge (List Equivalence)

To avoid rewriting the limit order book exchange invariant proofs, we prove that our tree implementation is homomorphic to the logical list-based representation of the queue.

First, we define the projection function `to_list` that flattens the tree into a list of tuples:
```coq
Fixpoint to_list {A} (t : tree A) : list (Z * Z * A) :=
  match t with
  | Leaf _ => nil
  | Node _ _ k oid sz _ l r =>
      to_list l ++ ((oid, sz, value) :: nil) ++ to_list r
  end.
```

We then prove that every AVL operation yields the exact same logical list representation as the reference list-based implementation.

### The Homomorphism Theorems
```coq
Theorem insert_homomorphism {A} : forall (t : tree A) (k oid sz : Z),
  to_list (insert t k oid sz) = list_insert (to_list t) k oid sz.

Theorem delete_homomorphism {A} : forall (t : tree A) (k : Z),
  to_list (delete t k) = list_delete (to_list t) k.

Theorem get_position_homomorphism {A} : forall (t : tree A) (k : Z),
  get_position_tree t k = list_get_position (to_list t) k.
```

Once these theorems are proved, Coq's compiler can substitute the abstract tree representation with the extracted OCaml tree code during code extraction, while the formal verification guarantees remain perfectly intact.

---

## 5. Estimate of Proof Engineering Effort

Proving the balance and height preservation of an AVL tree in Coq is a mathematically complex task. The following table provides a realistic projection of what to expect:

| Step / Phase | Scope of Work | Estimated Lines of Coq | Estimated Time |
| :--- | :--- | :--- | :--- |
| **1. Datatypes & Getters** | Define `tree`, `height`, `cumulative_size`, and BST predicates. | ~150 lines | 0.5 Days |
| **2. Rotations & Balancers** | Implement rotation cases and balance check wrappers. | ~250 lines | 1.0 Day |
| **3. Insertion Proofs** | Prove that `insert` preserves BST, `Balanced`, `ValidHeight`, and `ValidSize` invariants. | ~600 lines | 3.0 Days |
| **4. Deletion Proofs** | Prove that `delete` (requires successor search and structural swaps) preserves all invariants. | ~900 lines | 4.0 Days |
| **5. Position Proofs** | Define prefix-sum traversal and prove it yields correct cumulative sizes. | ~200 lines | 1.0 Day |
| **6. Homomorphism** | Prove equivalence to lists (`to_list` projections match list operations). | ~400 lines | 2.5 Days |
| **Total Effort** | | **~2,500 lines** | **12 Days** |

*Note: The primary difficulty lies in the deletion proof. Deleting a node from an AVL tree can trigger cascades of rotations along the path back to the root, generating dozens of structural subgoals that must be solved using custom Coq automation tactics (e.g. `lia` and helper lemmas for balancing cases).*
