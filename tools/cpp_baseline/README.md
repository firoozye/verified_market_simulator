# Reference C++20 Matching Engine Baseline

This directory contains the reference unverified C++20 limit order book matching engine used to quantify the formal verification performance tax in the Verified Market Simulator (VMS) paper (Section 5.3, Table 4).

## Overview

The reference C++ engine implements unverified, highly optimized imperative limit order book matching over the VMS Dense Binary Format (`TVMS`). It serves as the direct performance baseline against which the formally verified Rocq/OCaml core is evaluated.

### Architecture
- **Feed Parser:** Reads packed 34-byte binary message headers and streaming events (`TVMS`).
- **Data Structures:** Uses `std::map<int64_t, PriceLevel>` for price-ordered levels and `std::unordered_map<uint64_t, OrderRef>` for $O(1)$ order location lookups.
- **Compilation:** Compiled with GCC 13 `-O3 -std=c++20 -march=native`.

## Building and Running

To compile the C++ benchmark binary:
```bash
make
```

To run the benchmark against a binary dataset:
```bash
./cpp_matching_engine ../../data/output_dense.bin
```

Or run via Make:
```bash
make run
```

## Performance Benchmark Results

On full-session LOBSTER binary feeds (13.6M messages), the reference C++20 engine processes messages at **1.98M–2.31M msg/sec** per core with a median tick-to-fill latency of **380 ns**, establishing a baseline verification tax of **6.06%** for the formally verified Rocq engine (1.86M msg/sec).
