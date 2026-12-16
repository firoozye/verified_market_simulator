#!/usr/bin/env python3
"""Summarise logs of scripts/qsub_engine_comparison.sh: median and IQR of CPU time per engine
over the timed repetitions (STEP 3 only; warm-up and book checks are ignored).

Usage: python parse_engine_comparison_log.py <run.stdout> [<run2.stdout> ...]

With several logs (separate submissions), it prints each run's median per engine, then a
pooled table over all repetitions of all runs.
"""
import re
import sys

import numpy as np

MESSAGES = 5_582_652
ENGINES = [
    ("4a", "Verified: AVL tree queue (unguarded)"),
    ("4b", "Verified: AVL tree queue (guarded)"),
    ("4c", "Verified: extracted list queue"),
    ("5a", "Hand-written OCaml: O(n) shift"),
    ("5b", "Hand-written OCaml: O(S) prefix"),
    ("5c", "Hand-written OCaml: AVL tree"),
    ("cpp", "C++20 baseline (no queue positions)"),
    ("hbt", "hftbacktest 2.4.4 (no queue positions)"),
]
VMS_RUN = re.compile(r"^RUN: variant=(\S+)\s+cpu=\s*([\d.]+)s wall=\s*([\d.]+)s")
HBT_RUN = re.compile(r"^RUN: hftbacktest rep=\d+ cpu=([\d.]+)s wall=([\d.]+)s")


def parse(path):
    cpu = {e: [] for e, _ in ENGINES}
    wall = {e: [] for e, _ in ENGINES}
    timed = False
    with open(path) as fh:
        for line in fh:
            if line.startswith("=== STEP 3"):
                timed = True
            elif line.startswith("=== STEP 4"):
                timed = False
            if not timed:
                continue
            m = VMS_RUN.match(line)
            if m and m.group(1) in cpu:
                cpu[m.group(1)].append(float(m.group(2)))
                wall[m.group(1)].append(float(m.group(3)))
                continue
            m = HBT_RUN.match(line)
            if m:
                cpu["hbt"].append(float(m.group(1)))
                wall["hbt"].append(float(m.group(2)))
    return cpu, wall


def table(cpu, wall):
    med = {e: float(np.median(v)) for e, v in cpu.items() if v}
    print(f"{'Row':<5} | {'Engine':<38} | {'Reps':<4} | {'Median CPU':<10} | {'IQR CPU':<8} | "
          f"{'Throughput':<14} | {'Med wall':<8} | {'vs hbt':<6} | {'vs 4a':<6}")
    print("-" * 122)
    for e, desc in ENGINES:
        if e not in med:
            print(f"{e:<5} | {desc:<38} | 0    | (no runs)")
            continue
        q75, q25 = np.percentile(cpu[e], [75, 25])
        vs_hbt = f"{med[e] / med['hbt']:.2f}x" if "hbt" in med else "-"
        vs_4a = f"{med[e] / med['4a']:.2f}x" if "4a" in med else "-"
        print(f"{e:<5} | {desc:<38} | {len(cpu[e]):<4} | {med[e]:7.4f}s   | {q75 - q25:6.4f}s | "
              f"{MESSAGES / med[e]:9.0f} msg/s | {float(np.median(wall[e])):6.3f}s | {vs_hbt:<6} | {vs_4a:<6}")
    print("Ratios are median CPU time relative to hftbacktest and to verified row 4a (lower is faster).")


def main():
    runs = [parse(p) for p in sys.argv[1:]]
    if len(runs) == 1:
        table(*runs[0])
        return
    print("Per-run median CPU (s):")
    print(f"{'Row':<5} | " + " | ".join(f"run {i + 1:<3}" for i in range(len(runs))) + " | spread")
    for e, _ in ENGINES:
        meds = [float(np.median(c[e])) if c[e] else float("nan") for c, _ in runs]
        spread = (max(meds) - min(meds)) / min(meds) if all(m == m for m in meds) else float("nan")
        print(f"{e:<5} | " + " | ".join(f"{m:7.4f}" for m in meds) + f" | {spread:6.1%}")
    print("\nPooled over all runs:")
    table({e: sum((c[e] for c, _ in runs), []) for e, _ in ENGINES},
          {e: sum((w[e] for _, w in runs), []) for e, _ in ENGINES})


if __name__ == "__main__":
    main()
