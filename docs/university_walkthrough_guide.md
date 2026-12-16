# Lecture Guide: Walk-Through of the Verified Market Simulator Core

This guide provides a detailed, step-by-step narrative for a 20-minute live code demonstration during your university lecture. It covers multi-domain scaling, deterministic risk boundaries, and mathematical proofs of correctness.

---

## Walk-Through Overview
* **Goal**: Demonstrate how to eliminate execution risk in high-frequency trading by replacing traditional testing with mathematical proof, without sacrificing sub-microsecond latency.
* **Key Takeaways**:
  1. Multicore scaling using OCaml 5 lock-free atomic registers.
  2. The necessity of functional purity for formal verifiability.
  3. Proving state-dependent invariants over arbitrary order lists using induction in Rocq (Coq).
  4. Contrasting empirical unit tests with absolute mathematical correctness.

---

## Step 1: Lock-Free Shared Memory in OCaml 5 (5 Minutes)
**Module**: `corridor_protocol.ml` / `corridor_protocol.py`

### Narrative Script
Explain to the class that electronic trading systems must run across multiple CPU cores to scale, but sharing price feeds across threads typically requires operating system mutexes (locks). Mutexes block thread execution and introduce microsecond-level scheduling jitter, which is unacceptable on high-frequency paths.

Walk the students through the `corridor` record:
```ocaml
type corridor = {
  mutable price : int;
  mutable half_width : int;
  mutable variance : int;
}
```
Explain that standard mutable updates are not thread-safe. If one CPU core modifies these fields sequentially while another core reads them, a **torn read** will occur (e.g., reading a new price but an old variance), leading to corrupt strategy calculations.

Show the solution in the main engine:
* The entire record is wrapped inside an OCaml 5 `Atomic` reference:
  `let shared_corridor = Atomic.make (Corridor_protocol.create ())`
* When the slow price-feed domain calculates new parameters, it allocates an updated immutable record on the minor heap and swaps the pointer in a single 64-bit atomic instruction:
  `Atomic.set shared_corridor new_record`
* Reading threads access the pointer in a single clock cycle with zero locks:
  `let local_copy = Atomic.get shared_corridor`

This demonstrates how OCaml 5's removal of the Global Interpreter Lock (GIL) enables safe, lock-free parallel execution at hardware speeds.

---

## Step 2: The Deterministic Risk Firewall (4 Minutes)
**Module**: `risk_gate.ml`

### Narrative Script
Shift the focus to execution safety. The quoter must never violate inventory parameters, even if upstream alpha models produce faulty orders or overflow.

Walk the class through `check_order_size`:
```ocaml
let check_order_size position size params =
  if abs (position + size) <= params.max_position then
    size
  else
    0
```
Explain the logic: if the resulting position exceeds `max_position`, the order size is immediately reduced to `0`, neutralizing it.

Then, show the recursive sequence checker `process_orders`:
```ocaml
let rec process_orders position sizes params =
  match sizes with
  | [] -> position
  | sz :: rest ->
      let next_pos = position + check_order_size position sz params in
      process_orders next_pos rest params
```
Explain that this simulates a stream of orders arriving at the exchange, checking and filtering each order dynamically.

**Key Teaching Point**: Emphasize that these functions are **purely functional, side-effect-free, and deterministic**. Purity is the essential bridge to formal methods; because the functions contain no database lookups or network calls, they can be treated as pure mathematical equations.

---

## Step 3: Formal Verification in Rocq/Coq (6 Minutes)
**Modules**: `RiskGate.v` and `SafetyProofs.v`

### Narrative Script
Open `RiskGate.v` and show the class how the OCaml record and function definitions translate directly into type-theoretic definitions. Point out `Z` representing arbitrary-precision integers, preventing machine-level integer overflow bugs.

Open `SafetyProofs.v` and walk the class through the theorems:
1. **Single-Order Invariant**: `check_order_size_bounds_safe`
   ```coq
   Theorem check_order_size_bounds_safe : forall (pos size: Z) (params: Params.t),
     Z.abs pos <= Params.max_position params ->
     Z.abs (pos + (check_order_size pos size params)) <= Params.max_position params.
   ```
   Explain that this asserts a state-dependent invariant: if the current position is within limits, the resulting position after the risk check is mathematically guaranteed to remain within limits.
   Walk through the proof steps:
   * `unfold check_order_size.`: Expands the function body.
   * `destruct (Z.leb ...) eqn:Hleb.`: Splits the proof into two logical cases (order accepted or rejected).
   * Explain how Coq solves both branches, proving the invariant holds for every possible integer input.

2. **Sequence-List Invariant**: `process_orders_bounds_safe`
   ```coq
   Theorem process_orders_bounds_safe : forall (sizes : list Z) (pos : Z) (params : Params.t),
     Z.abs pos <= Params.max_position params ->
     Z.abs (process_orders pos sizes params) <= Params.max_position params.
   ```
   Explain that this extends the proof to list sequences. Show the tactic:
   * `induction sizes as [| sz rest IH].`: Performs structural induction on the list.
   * Explain how Coq checks the base case (empty list `[]`) and uses the inductive hypothesis (`IH`) to prove that any arbitrary list of orders of any length is guaranteed to execute safely.

---

## Step 4: Verification vs. Empirical Testing (5 Minutes)
**Module**: `test_quoter.ml`

### Narrative Script
Conclude the walkthrough by comparing unit testing to mathematical proof.

Walk through the unit tests:
```ocaml
assert_equal 10 (check_order_size 90 10 params) "Should allow size 10";
assert_equal 0 (check_order_size 95 10 params) "Should reject size 10";
```
Explain that the unit test validates a few discrete scenarios. While useful for checking compilation and sanity, testing cannot prove that the code is safe for the infinite set of possible integer inputs or order sequences.

In contrast, the Rocq proof checks the code across the entire infinite parameter space of $\mathbb{Z}$ and arbitrary list lengths simultaneously. It guarantees that the compiled binary is structurally incapable of violating risk parameters under any conditions.
