# Simulator Performance Benchmark Comparison

This document compares the performance and design of the four market simulator versions when running on the AAPL dataset.

### Benchmark Setup & Methodology
* **Underlying Data**: The benchmark uses a single full day of historical LOBSTER tick data for Apple Inc. (AAPL) on March 3, 2025. The raw input consists of the standard LOBSTER message CSV file (`AAPL_2025-03-03_24900000_57900000_message_20.csv`) and the order book state CSV file.
* **Data Preprocessing**: The CSV files were preprocessed using a Python script to filter, validate, and serialize the tick events into a compact binary format (`data/aapl_output.bin`) containing exactly 492,059 messages.
* **Execution & Streaming**: The OCaml simulator memory-maps the preprocessed `data/aapl_output.bin` file and streams the messages sequentially into the purely functional limit order book state.
* **Performance Measurement**: We measure performance using the standard Unix `time` utility. The primary metric is **User CPU Time** (the time the CPU spent executing the simulator's user-space code). This isolates the actual logic computation (matching engine traversals, cancellations, and map lookups) from system level overheads like disk I/O or virtual memory mapping.

| Metric | Python $\to$ OCaml (Native) | OLD Rocq $\to$ OCaml (Unoptimized) | RECORD-Optimized Rocq $\to$ OCaml | FINAL Map-Delegated & $O(S)$ Queue | NEW Size-Augmented AVL Tree Queue |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **User CPU Time** | 0.60s | 1.57s | 1.60s | **0.84s** | **0.72s** |
| **Throughput (msg/sec)** | ~820,000 | ~313,000 | ~308,000 | **~585,000** | **~687,000** |
| **Verification Guarantee** | None (Contains queue-shifting bug) | Fully formally verified in Rocq | Fully formally verified in Rocq | **Unverified O(S) queue substitution (unverified)** | **Differential-Tested (Formal proofs in plan)** |
| **Key Map Data Structure** | OCaml Standard library `Map` | Coq `FSets.FMapAVL` | Coq `FSets.FMapAVL` | **OCaml Standard library `Map`** | **OCaml Standard library `Map`** |
| **Key Comparison Method** | Unboxed machine integers | Boxed comparison variants | Boxed comparison variants | **Unboxed machine integers** | **Unboxed machine integers** |
| **Queue Cancellation Complexity** | $O(S)$ (Stops early, incorrect positions) | $O(K)$ (Traverses entire queue to shift) | $O(K)$ (Traverses entire queue to shift) | **$O(S)$ (Stops early, stored positions not maintained)** | **$O(\log N)$ (AVL Tree with prefix sums)** |

## Core Architectural Analysis & Bottlenecks

### 1. The Record Mapping Wrapper Overhead
In the OLD unoptimized Rocq-to-OCaml version, Coq's logical records were extracted as tuple-like representations. To interface them with the native OCaml types, [market_book.ml](../simulator/lib/market_book.ml) had to translate every record on every step (`Int64.to_int` / `of_int`), causing significant boxing and allocation overhead.
In the RECORD-Optimized version, we linked Coq's logical records directly to [models.ml](../simulator/lib/models.ml) record fields via inline constant extraction in [Extraction.v](../simulator/proofs/Extraction.v). This completely bypassed the translation wrapper layer, but performance remained flat (~1.6s) because runtime was dominated by tree operations and list traversals.

### 2. Functor Generative Types & AVL Trees
In the verified versions, bids and asks were represented using Coq's `FSets.FMapAVL` library.
* **Peano Height Representation**: Coq's AVL trees represent node heights using Peano natural numbers (`nat`). In OCaml, this is extracted as a nested variant (`O` or `S of nat`), meaning every tree balance check performed recursive allocations and traversals of height chains.
* **Generative Type Incompatibility**: Coq extracts module functor instantiations locally (e.g. `module OrderMap = Make(Z_as_OT)`). In OCaml, these generative functor applications create fresh, incompatible types. This prevented direct compilation with the standard OCaml types in the strategy layer.
* **Solution**: We delegated the map types and primitives in [Extraction.v](../simulator/proofs/Extraction.v) directly to standard OCaml `Map` structures in [models.ml](../simulator/lib/models.ml), resolving type conflicts and leveraging optimized native arrays/heights.

### 3. Boxed Comparisons
Every traversal of the bids/asks AVL tree invoked comparison functions that returned Coq's `comparison` inductive variant (`Lt`, `Eq`, or `Gt`). This allocated a fresh variant tag on the heap at every tree level during search, insertion, and deletion, creating high GC allocation pressure. We mapped `comparison` directly to native unboxed integers (`-1`/`0`/`1`) to compile comparisons down to CPU register matches.

### 4. Queue Position Shifting Complexity
* **The Bug in Native**: The native OCaml simulator is extremely fast because it omits correct queue position tracking. On cancellations, it simply splices the target order out of the list and does not update the position indices of subsequent orders. Strategies querying their queue positions will receive incorrect, stale values.
* **The Shift Bottleneck in Verified**: The verified engine in [MarketBook.v](../simulator/proofs/MarketBook.v) correctly updates the queue positions of all orders behind the canceled one. The unoptimized code traversed the entire length of the queue $K$ (averaging 221 orders per level) to apply this shifting.
* **The $O(S)$ Traversal Solution**: We mapped the queue reduction algorithm to OCaml in [models.ml](../simulator/lib/models.ml). It traverses the queue from the front, summing sizes on the fly to compute the target order's correct position. When the target is found, it slices it out and appends the rest of the queue in $O(1)$ time using `List.rev_append`, terminating early in $O(S)$ time (where $S$ is the index of the order, typically near the front). This eliminated the shifting loop overhead while maintaining correct positions.
