# Implementation Plan: Verified L2/L3 Modular Architecture Split

This plan details the steps required to split the Verified Market Simulator (VMS) codebase into a unified interface supporting both Level 2 (aggregated price-level depth) and Level 3 (order-by-order queue tracking) data feeds, maximizing reuse of both code and formal verification proofs.

---

## 1. Step 1: Define the Unified Interface (`Order_book.S`)

We define the core signature (interface) that represents the common operations any order book must support. This will be created in a new file `simulator/lib/order_book.mli`.

```ocaml
module type S = sig
  (* Abstract type representing the state of the order book *)
  type t

  (* Emtpy book constructor *)
  val empty : t

  (* Core query functions utilized by the strategy engine *)
  val best_bid : t -> int
  val best_ask : t -> int
  val get_mid : t -> int
  val volume_at_price : t -> price:int -> int
end
```

---

## 2. Step 2: Implement the Level 2 Book (`L2_book.ml`)

The Level 2 implementation tracks only the aggregate volume at each price level, discarding individual order IDs and queue positions.

```ocaml
module L2Book : Order_book.S = struct
  type t = {
    bids : int Map.M(Int).t; (* Map from price to total volume *)
    asks : int Map.M(Int).t;
  }

  let empty = { bids = Map.empty (module Int); asks = Map.empty (module Int) }

  let best_bid book = (* Get max price in bids map *) ...
  let best_ask book = (* Get min price in asks map *) ...
  let get_mid book = (best_bid book + best_ask book) / 2
  let volume_at_price book ~price = ...
end
```

---

## 3. Step 3: Adapt the existing Level 3 Book (`Market_book.ml`)

Our existing order book tracks individual order IDs and queue priorities. We wrap this structure to satisfy the same signature.

```ocaml
module L3Book : Order_book.S = struct
  (* The internal state remains complex (e.g. tracking queue priority queues) *)
  type t = Market_book.t 

  let empty = Market_book.empty
  let best_bid book = Market_book.best_bid book
  let best_ask book = Market_book.best_ask book
  let get_mid book = Market_book.get_mid_price book
  let volume_at_price book ~price = Market_book.volume_at book price
end
```

---

## 4. Step 4: Parameterize the Strategy Engine via Functors

We refactor `mean_reversion_strategy.ml` to compile against the abstract `Order_book.S` interface instead of the concrete L3 `Market_book` module.

```ocaml
(* mean_reversion_strategy.ml *)
module Make (Book : Order_book.S) = struct
  (* All strategy logic accesses the book via the parameterized Book module *)
  let calculate_quotes params state (book : Book.t) =
    let mid = Book.get_mid book in
    (* compute spreads using Book.volume_at_price, etc. *)
    ...
end
```

At compilation/startup, you select which feed is active:
```ocaml
(* In your L3 parallel runner *)
module L3Strategy = Mean_reversion_strategy.Make(L3Book)

(* In your L2 optimized runner *)
module L2Strategy = Mean_reversion_strategy.Make(L2Book)
```

---

## 5. Step 5: Parameterize the Rocq Verification Proofs

To preserve formal verification safety guarantees across both feeds, we lift the order book definition to an abstract typeclass or parameter inside Rocq.

### Rocq Interface (`OrderBookSpec.v`)
```coq
Module Type OrderBook.
  Parameter t : Type.
  Parameter best_bid : t -> Z.
  Parameter best_ask : t -> Z.
  Parameter get_mid : t -> Z.
End OrderBook.
```

### Rocq Proof Refactoring (`SafetyProofs.v`)
```coq
Require Import ZArith.
Require Import RiskGate.
Require Import OrderBookSpec.

(* We prove that the risk gate guarantees position safety, parameterized by any book *)
Module Safety (Book : OrderBook).
  Theorem check_order_size_bounds_safe : forall (pos size: Z) (params: Params.t) (book: Book.t),
    Z.abs pos <= Params.max_position params ->
    Z.abs (pos + (check_order_size pos size params)) <= Params.max_position params.
  (* The proof structure remains unchanged because the risk gate logic is pure *)
End Safety.
```
This isolates the safety proof of your trading loops from the L2/L3 database representation, allowing you to deploy the L2-only backend with full mathematical safety guarantees.
