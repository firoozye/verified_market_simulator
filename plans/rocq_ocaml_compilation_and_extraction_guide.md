# Compiling and Running the Market Book Simulator

This guide outlines how to compile the OCaml codebase, compile the Rocq (Coq) files, run the extraction to generate OCaml code, and explains the performance implications.

## 1. Automated Build with Dune

The build system in [dune-project](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/dune-project) and the proofs directory's [dune](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/dune) configuration are set up to automate the entire Rocq compilation and extraction pipeline. 

Running the following command in the repository root will compile the Rocq proofs, extract them to OCaml, and build the executable:

```bash
opam exec -- dune build
```

This commands executes the following pipeline under the hood:
1. Compiles the Rocq files [Models.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/Models.v) and [MarketBook.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/MarketBook.v) into `.vo` compiled object files.
2. Runs the extraction command defined in [Extraction.v](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/proofs/Extraction.v) to generate `market_book_extracted.ml` in the build directory.
3. Compiles the extracted code into the `extracted_proofs` OCaml library.
4. Compiles the OCaml wrapper [market_book.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book.ml) and links it with the main runner binary in [main.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/bin/main.ml).

---

## 2. Manual Extraction Command Line

If you want to manually run the Rocq compiler (`coqc`) to compile the proofs and generate the OCaml files without Dune, you can do so by executing the following commands in order:

1. **Clean the workspace** to prevent conflicting build artifacts:
   ```bash
   rm -f simulator/proofs/*.vo simulator/proofs/*.glob simulator/proofs/*.ok simulator/proofs/*.cache
   ```

2. **Compile the base models**:
   ```bash
   opam exec -- coqc -R simulator/proofs proofs simulator/proofs/Models.v
   ```

3. **Compile the matching engine logic**:
   ```bash
   opam exec -- coqc -R simulator/proofs proofs simulator/proofs/MarketBook.v
   ```

4. **Execute the OCaml extraction**:
   ```bash
   opam exec -- coqc -R simulator/proofs proofs simulator/proofs/Extraction.v
   ```
   This will output the generated file `market_book_extracted.ml` directly into the `simulator/proofs/` directory.

---

## 3. Why the Verified Rocq Version is Slower

Comparing the original native OCaml implementation (which we saved in [market_book_ocaml.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book_ocaml.ml)) against the extracted Rocq version in [market_book.ml](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book.ml) highlights a few performance bottlenecks in the verified version:

1. **Frequent Type Conversions**:
   On every incoming message in the verified version, we must translate OCaml models into the extracted Rocq representations. For instance, [convert_message](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book.ml#L22) and [convert_order](file:///home/firoozye/cluster_storage_active/dev/The-Verified-Market-Simulator/simulator/lib/market_book.ml#L10) convert fields like `Int64` to OCaml native `int` or `Z` (arbitrary-precision integers) and map variant types. This incurs significant allocation overhead for every order book event.

2. **Memory Allocations and GC Pressure**:
   Rocq's standard libraries use inductive tree representations for maps (like `FMapAVL`). In the generated OCaml code, updating the order book maps (asks, bids, and order maps) is strictly purely functional and allocates brand-new tree nodes on every insertion or deletion, increasing garbage collection frequency.

3. **Inlined Arithmetic & Functional Structures**:
   Although basic mathematical operators are extracted to native OCaml operators using inlining annotations (such as `Extract Inlined Constant Z.add => "(+)"`), the structural recursive schemes (e.g. fold, filter-and-shift tail recursion) required to make the matching engine formally checkable in Coq add extra lookup layers and execution paths compared to direct native loops or mutable state alternatives.
