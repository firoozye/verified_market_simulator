#!/usr/bin/env python3
"""Compare two final-book level CSVs (side,price,volume,n_orders), e.g. VMS's
`--dump-book-csv` output against the C++ baseline's `--dump-levels` output.

Usage: python compare_levels_csv.py <reference_levels.csv> <other_levels.csv> [label]

Prints one summary line in the same form as compare_hftbacktest.py; exits 1 on any mismatch.
"""
import csv
import sys


def load(path):
    with open(path) as fh:
        return {(r["side"], int(r["price"])): (int(r["volume"]), int(r["n_orders"]))
                for r in csv.DictReader(fh)}


def main():
    ref, other = load(sys.argv[1]), load(sys.argv[2])
    label = sys.argv[3] if len(sys.argv) > 3 else "other"
    only_ref = set(ref) - set(other)
    only_other = set(other) - set(ref)
    common = set(ref) & set(other)
    vol = [k for k in common if ref[k][0] != other[k][0]]
    cnt = [k for k in common if ref[k][1] != other[k][1]]
    print(f"levels: vms={len(ref)} {label}={len(other)} only_vms={len(only_ref)} "
          f"only_{label}={len(only_other)} volume_mismatch={len(vol)} order_count_mismatch={len(cnt)}")
    for k in sorted(only_ref)[:5]:
        print("  only in VMS:", k, ref[k])
    for k in sorted(only_other)[:5]:
        print(f"  only in {label}:", k, other[k])
    for k in sorted(vol + cnt)[:5]:
        print("  differs:", k, "vms", ref[k], label, other[k])
    sys.exit(1 if (only_ref or only_other or vol or cnt) else 0)


if __name__ == "__main__":
    main()
