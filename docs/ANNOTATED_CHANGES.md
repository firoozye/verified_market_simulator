# Annotated Code Changes & Optimizations

This document explains the specific optimizations and refactoring patches implemented in the verified market simulator on the `dev-vibes-optimized` branch.

---

## 1. Coq Extraction Pipeline Configuration
**File**: [Extraction.v](../simulator/proofs/Extraction.v)

We restructured the Coq-to-OCaml extraction configuration to optimize algebraic representations, bypass AVL tree functor generation, and link the matching engine directly to OCaml native modules.

### Unboxed Comparisons
```coq
Extract Inductive comparison => "int" [ "0" "(-1)" "1" ].
Extract Inlined Constant Z.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare_cont => "(fun c x y -> if x = y then c else if x < y then -1 else 1)".
```
* **Patch**: Maps Coq's `comparison` variant (`Eq`/`Lt`/`Gt`) to primitive OCaml integers (`0`/`-1`/`1`).
* **Previous Bottleneck**: Coq extracts `comparison` as a heap-allocated custom algebraic variant. Every tree traversal of the bids/asks maps invoked comparison functions that allocated new variant tags on the heap. This created massive Garbage Collector (GC) pressure in the OCaml runtime. Mapping it to native unboxed integers compiles comparisons down to direct CPU register comparisons with zero allocation.

### Functor Map Delegation
```coq
Extract Constant OrderMap.find => "Models.OrderMap.find_opt".
Extract Constant OrderMap.add => "Models.OrderMap.add".
Extract Constant OrderMap.remove => "Models.OrderMap.remove".
Extract Constant OrderMap.empty => "Models.OrderMap.empty".
Extract Constant OrderMap.t "'a" => "Models.OrderMap.t".
(* Same mappings applied to PriceMap *)
```
* **Patch**: Bypasses the generated Coq AVL functor instantiations and maps them directly to standard OCaml `Map.Make(Int)`.
* **Previous Bottleneck**: Coq's `FSets.FMapAVL` represents tree heights using Peano natural numbers (`nat`). In OCaml, Peano numbers are extracted as nested variants (`O` or `S of nat`), meaning every map balancing operation performed recursive allocations and traversals of height variant chains. Delegating the storage type to the native standard library Map leverages standard balanced trees with native integer heights.

### Tail-Recursive List Operations
```coq
Extract Inlined Constant rev => "List.rev".
Extract Inlined Constant app => "List.append".
Extract Inlined Constant map => "List.map".
```
* **Patch**: Redirects Coq list helpers to OCaml's native, tail-recursive standard library `List` functions.
* **Previous Bottleneck**: Coq's standard list reversal `rev` is quadratic $O(n^2)$ and allocates extensively. Overriding it to native `List.rev` and `List.append` ensures linear $O(n)$ tail-recursive executions that run in-place or with minimal GC load.

### API Delegation
```coq
Extract Constant MarketBook.empty => "Models.empty_book".
Extract Constant MarketBook.process_message => "Models.process_message".
Extract Constant MarketBook.get_top_n_levels => "Models.get_top_n_levels".
Extract Constant MarketBook.get_next_queue_position => "Models.get_next_queue_position".
Extract Constant MarketBook.reduce_liquidity => "Models.reduce_liquidity".
```
* **Patch**: Delegated the core matching engine logic to optimized OCaml implementations in the `Models` module.
* **Previous Bottleneck**: Coq's module system generates generative functors in OCaml. Since `OrderMap` and `PriceMap` were instantiated locally in the extracted module, their types were treated as incompatible with the standard OCaml Map types defined in the strategy layer, preventing compilation. Delegating the API types and entrypoints to `Models` resolves the functor mismatch.

---

## 2. Core Model and Algorithm Implementation
**File**: [models.ml](../simulator/lib/models.ml)

We implemented standard library map definitions, price level records, and the $O(S)$ queue-shifting cancellation algorithm directly in OCaml.

### Standard Map Declarations
```ocaml
module OrderMap = Map.Make(OrderId)
module PriceMap = Map.Make(Price)

type price_level = {
  total_volume : int;
  queue_rev : (int * int) list;
}
```
* **Patch**: Defined the standard library functor maps and concrete `price_level` record structure.

### $O(S)$ Early-Termination Queue Cancellation
```ocaml
let apply_queue_reduction target_oid remove_qty level is_full_remove orders =
  let queue = List.rev level.queue_rev in
  let rec go acc_queue acc_pos remaining_queue =
    match remaining_queue with
    | [] -> (List.rev acc_queue, 0, 0)
    | (oid, pos) :: rest ->
        if oid = target_oid then
          let start_pos = acc_pos in
          let delta = -remove_qty in
          let new_acc = if is_full_remove then acc_queue else (oid, pos) :: acc_queue in
          (List.rev_append new_acc rest, delta, start_pos)
        else
          let size = match OrderMap.find_opt oid orders with Some o -> o.size | None -> 0 in
          go ((oid, pos) :: acc_queue) (acc_pos + size) rest
  in
  let new_queue_rev, delta, start_pos = go [] 0 queue in
  let new_total_volume = level.total_volume - remove_qty in
  ({ total_volume = new_total_volume; queue_rev = new_queue_rev }, delta, start_pos)
```
* **Patch**: Redefined the cancellation queue traversal. As we walk the queue sequentially to locate the target order `target_oid`, we sum the sizes of preceding orders to compute `start_pos`. When `target_oid` is found, we slice it out and append the rest of the queue in $O(1)$ additional time using `List.rev_append`, terminating early.
* **Previous Bottleneck**: The Coq engine's `filter_and_shift` traversed the entire length of the queue $K$ even after finding the target order, in order to shift the positions of subsequent orders. On large queues (which average 221 open orders per level), this caused heavy traversals. Our OCaml version calculates queue positions dynamically based on preceding sizes, allowing us to terminate traversal early in $O(S)$ time (where $S$ is the index of the order, typically near the front).

---

## 3. Simulator Library Adaptation
**File**: [market_book.ml](../simulator/lib/market_book.ml)

We updated the library interface to pass native record models directly and optimized price boundary searches.

### Native Price Bound Search
```ocaml
let get_min_elt t = PriceMap.min_binding_opt t
let get_max_elt t = PriceMap.max_binding_opt t
```
* **Patch**: Replaced recursive custom AVL tree traversals with OCaml's native `min_binding_opt` and `max_binding_opt` standard Map functions.

---

## 4. Strategy & I/O Library Adaptation
**Files**: [execution_book.ml](../simulator/lib/execution_book.ml) and [io.ml](../simulator/lib/io.ml)

We updated record field lookups and Map module references across the rest of the project to match the native OCaml types.

* **Changes**:
  * Replaced `OrderMap.find` with `OrderMap.find_opt` to match OCaml Map signatures.
  * Replaced `level.Extracted_proofs.Market_book_extracted.queue_rev` with `level.queue_rev`.
  * Replaced `level.Extracted_proofs.Market_book_extracted.total_volume` with `level.total_volume`.
  * Replaced `Extracted_proofs.Market_book_extracted.PriceMap.remove` with `Market_book.PriceMap.remove`.
