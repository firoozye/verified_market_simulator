# Production Python Feed Pipeline

This directory contains the Python modules for the TVMS binary feed data pipeline:

- `binary_format/`: TVMS v1 little-endian dense binary format serializer (`serialise_dense`) and deserializer (`deserialise_dense`).
- `preprocessor/`: High-precision nanosecond timestamp parser and LOBSTER CSV to TVMS dense binary converter.

The unverified prototype Python order book simulator and earlier experimental strategies have been retired to `legacy/python_simulator/`. The production verified simulation engine is implemented in Rocq and OCaml under `simulator/`.
