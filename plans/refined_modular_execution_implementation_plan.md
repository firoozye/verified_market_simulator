# Refined Implementation Plan: Modular Execution & Feed Abstraction

This document outlines the detailed implementation roadmap, OCaml module signatures, and algorithm designs to implement the modular execution libraries and the feed/gateway abstractions in the Verified Market Simulator (VMS).

---

## 1. Directory Layout & Module Registrations

We will introduce the new modules into the core OCaml simulator library without affecting the verified logic or changing the public API of the matching engine.

```
simulator/
├── lib/
│   ├── feed_handler.mli          (* Abstract Feed Handler interface *)
│   ├── execution_gateway.mli     (* Abstract Execution Gateway interface *)
│   ├── mm_utils.mli              (* Market Making Utilities signature *)
│   ├── mm_utils.ml               (* Market Making Utilities implementation *)
│   ├── exec_utils.mli            (* Optimal Execution Utilities signature *)
│   ├── exec_utils.ml             (* Optimal Execution Utilities implementation *)
│   └── dune                      (* Updated to register new modules *)
```

### Updates to `simulator/lib/dune`:
```dune
(library
 (name simulator_lib)
 (libraries yojson extracted_proofs simulator_models)
 (modules algo_book execution_book io market_book backtest_utils 
          size_augmented_queue feed_handler execution_gateway mm_utils exec_utils))
```

---

## 2. Core Abstraction Signatures (`.mli` files)

### A. Feed Handler Interface (`feed_handler.mli`)
```ocaml
module type S = sig
  type t
  val init : string -> t
  val subscribe : t -> (Models.message -> unit) -> unit
  val start : t -> unit
  val stop : t -> unit
end
```

### B. Execution Gateway Interface (`execution_gateway.mli`)
```ocaml
module type S = sig
  type t
  type fill_callback = order_id:int -> size:int -> price:int -> unit
  type cancel_callback = order_id:int -> unit

  val init : unit -> t
  val submit_limit : t -> price:int -> size:int -> side:Models.side -> int
  val cancel : t -> order_id:int -> unit
  
  val register_fill_callback : t -> fill_callback -> unit
  val register_cancel_callback : t -> cancel_callback -> unit
end
```

---

## 3. Market Making Utilities (`mm_utils.ml`)

The core algorithm is `reconcile` (passive queue diffing), which compares active resting orders to desired quotes and generates the minimal action set while preserving queue priority.

```ocaml
type active_order = { id : int; price : int; size : int }
type desired_quote = { price : int; size : int }

type action =
  | Submit of int * int * Models.side (* price, size, side *)
  | Cancel of int                     (* order_id *)
  | Modify of int * int               (* order_id, new_size *)

let reconcile (active : active_order list) (desired : desired_quote list) (side : Models.side) : action list =
  (* 1. Map resting orders by price to check for existing priority *)
  let resting_by_price = List.fold_left (fun acc ord -> 
    Map.add ord.price ord acc
  ) Map.empty active in

  (* 2. Reconcile desired quotes against resting orders *)
  let actions, matched_ids = List.fold_left (fun (acts, matched) quote ->
    match Map.find_opt quote.price resting_by_price with
    | Some existing ->
        if existing.size = quote.size then
          (* Price and size match: Keep resting order to preserve queue priority *)
          (acts, Set.add existing.id matched)
        else
          (* Size changed: Issue modify or partial cancel *)
          (Modify (existing.id, quote.size) :: acts, Set.add existing.id matched)
    | None ->
        (* No resting order at this price: Submit new limit order *)
        (Submit (quote.price, quote.size, side) :: acts, matched)
  ) ([], Set.empty) desired in

  (* 3. Cancel any active resting orders that are no longer in our desired quotes *)
  let cancels = List.fold_left (fun acc ord ->
    if Set.mem ord.id matched_ids then acc
    else Cancel ord.id :: acc
  ) [] active in

  cancels @ actions

let calculate_volatility_stop (bid : int) (ask : int) (max_spread : int) : bool =
  let spread = ask - bid in
  spread > max_spread
```

---

## 4. Optimal Execution Utilities (`exec_utils.ml`)

### Almgren-Chriss Discretization
Given a total liquidation volume $X_0$ over $N$ steps with risk aversion $\lambda$ and market impact parameters, the optimal slice size on step $k$ is computed using the hyperbola trajectory:

$$X_j = \frac{\sinh(\kappa (T - t_j))}{\sinh(\kappa T)} X_0$$

```ocaml
type trajectory_params = {
  total_volume : int;
  total_steps : int;
  risk_aversion : float;      (* Lambda *)
  temp_impact : float;         (* Eta *)
  perm_impact : float;         (* Gamma *)
  volatility : float;          (* Sigma *)
}

let calculate_almgren_chriss_trajectory params =
  let lambda = params.risk_aversion in
  let sigma = params.volatility in
  let eta = params.temp_impact in
  let gamma = params.perm_impact in
  
  (* Calculate the characteristic decay constant kappa *)
  let kappa = sqrt (lambda * (sigma ** 2.0) / (eta - 0.5 * gamma)) in
  
  let rec compute_steps acc j =
    if j > params.total_steps then List.rev acc
    else
      let t_j = float j in
      let t_total = float params.total_steps in
      let ratio = sinh (kappa * (t_total - t_j)) / sinh (kappa * t_total) in
      let target_pos = int_of_float (ratio * float params.total_volume) in
      compute_steps (target_pos :: acc) (j + 1)
  in
  compute_steps [] 0
```

---

## 5. Mock Implementations for Backtesting

We implement a wrapper file `simulator/lib/simulated_harness.ml` that instantiates these signatures for simulation:

```ocaml
module SimFeedHandler = struct
  type t = { mutable active : bool; file_path : string }
  let init path = { active = false; file_path = path }
  let subscribe t callback =
    (* Memory-map .tvms file and stream ticks sequentially *)
    ...
  let start t = t.active <- true
  let stop t = t.active <- false
end

module SimExecutionGateway = struct
  type t = {
    mutable fill_cb : fill_callback option;
    mutable cancel_cb : cancel_callback option;
  }
  let init () = { fill_cb = None; cancel_cb = None }
  let submit_limit t ~price ~size ~side =
    (* Directly push action into the in-memory Execution_book *)
    ...
end
```

---

## 6. Implementation Phases

### Phase 1: Define Signatures and Add Files
*   Create `feed_handler.mli` and `execution_gateway.mli` in `simulator/lib/`.
*   Implement `mm_utils.ml` (passive reconciler and volatility stop) and `exec_utils.ml` (Almgren-Chriss model and TWAP generator).
*   Add modules to `simulator/lib/dune`.

### Phase 2: Refactor Simulator Event Loop (`main.ml`)
*   Refactor the main event loop in `simulator/bin/main.ml` to instantiate the backtester using the new `SimFeedHandler` and `SimExecutionGateway` modules.
*   Verify that sequential single-asset backtests compile and run with zero regression in User CPU time.

### Phase 3: Differential testing
*   Write unit tests in `simulator/tests/test_suite.ml` verifying that `reconcile` accurately calculates queue diffs and preserves order IDs for resting prices.
*   Assert that Almgren-Chriss trajectories yield monotonically decreasing volume target arrays.
