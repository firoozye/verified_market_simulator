# Implementation Plan: Strategy A (Optimized Rocq $\to$ OCaml Extraction)

This plan details how to optimize the extraction pipeline to achieve native OCaml performance while keeping the formal verification guarantees intact.

---

## Step 1: Switch to Native Unboxed Integers in OCaml
Currently, [models.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/models.ml) defines `OrderId`, `Price`, and `Size` as `Int64`. On 64-bit systems, `Int64` is a boxed type, which means every arithmetic operation and map key lookup requires dereferencing a heap-allocated box.

We will switch them to OCaml's native `int` (which is a 63-bit signed unboxed integer):
```diff
-module OrderId = Int64
-module Price = Int64
-module Size = Int64
+module OrderId = Int
+module Price = Int
+module Size = Int
```

---

## Step 2: Implement Checked Conversions (Capture Overflows)
Since we are using 63-bit unboxed integers, we must capture any potential 64-bit integer overflows when parsing the binary LOBSTER data in [main.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/bin/main.ml).

We will add a helper function:
```ocaml
let int_of_int64_safe (v : int64) : int =
  let min_int_64 = Int64.of_int min_int in
  let max_int_64 = Int64.of_int max_int in
  if v < min_int_64 || v > max_int_64 then
    failwith "LOBSTER value overflowed OCaml 63-bit native int"
  else
    Int64.to_int v
```
We will wrap all `read_uint64_le` and `read_int64_le` calls in `main.ml` with this safety check, guaranteeing that our unboxed representation is valid and warning us immediately if an overflow occurs.

---

## Step 3: Direct Type Mapping in Extraction
We will configure [Extraction.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/Extraction.v) to map Rocq's inductive and record types directly to our native OCaml representations. 

We will add the following mapping directives:
```coq
Extract Inductive side => "Models.side" [ "Models.Buy" "Models.Sell" ].
Extract Inductive event_type => "Models.event_type" [
  "Models.Unknown" "Models.Submit" "Models.Cancel" "Models.Delete"
  "Models.ExecuteVisible" "Models.ExecuteHidden" "Models.CrossTrade" "Models.TradingHalt"
].
Extract Record order => "Models.order" [ "id" "size" "price" ].
Extract Record message => "Models.message" [ "event_type" "direction" "time_ns" "order" ].
Extract Record queue_position_delta => "Models.queue_position_delta" [ "side" "price" "delta" "start_queue_position" ].
```

---

## Step 4: Remove the Conversion Wrapper Layer
Once the extracted Rocq types are mapped directly to OCaml native types, they will be identical in memory. We can rewrite [market_book.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book.ml) to completely remove the translation helpers:

*   Remove `convert_order`
*   Remove `convert_message`
*   Remove `convert_side`
*   Pass native records directly to `Extracted_proofs.Market_book_extracted.process_message` and other functions.

---

## Step 5: Build and Run Benchmarks
1. Clean and compile the updated pipeline:
   ```bash
   opam exec -- dune build
   ```
2. Benchmark execution speed to verify the performance gain.
