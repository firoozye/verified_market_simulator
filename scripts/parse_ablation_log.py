#!/usr/bin/env python3
import sys
import re
import numpy as np
from collections import defaultdict

def parse_log(filename):
    dense_data = defaultdict(lambda: {"cpu": [], "wall": [], "decode_cpu": [], "throughput": [], "words": [], "gc": []})
    demo_data = defaultdict(lambda: {"cpu": [], "wall": [], "decode_cpu": [], "throughput": [], "words": [], "gc": []})
    parity = {}
    
    current_section = "dense"
    last_decode_cpu = 0.0
    skip_next_run = False
    
    with open(filename, "r") as f:
        for line in f:
            line = line.strip()
            if "STEP 2: Main Ablation Benchmark" in line:
                current_section = "dense"
            elif "STEP 3: Continuity Benchmark" in line:
                current_section = "demo"
            elif "STEP 4:" in line:
                current_section = None
            elif "[Warmup]" in line:
                skip_next_run = True
                continue
                
            # PARITY: PASS (variant=4c orders=79165/79165 bids=true asks=true delta_hash=ba3d13a98d008ded/ba3d13a98d008ded)
            m_par = re.search(r"PARITY:\s+(\w+)\s+\(variant=(\S+)\s+orders=(\d+)/(\d+)\s+bids=(\S+)\s+asks=(\S+)\s+delta_hash=([0-9a-fA-F]+)/([0-9a-fA-F]+)\)", line)
            if m_par:
                status, var, o1, o2, b_match, a_match, h1, h2 = m_par.groups()
                parity[var] = {
                    "status": status,
                    "orders": f"{o1}/{o2}",
                    "bids": b_match,
                    "asks": a_match,
                    "hash": f"{h1}/{h2}"
                }
                continue

            # DECODE: cpu 3.130s | wall 3.138s | 5582652 messages
            m_dec = re.search(r"DECODE:\s+cpu\s*([0-9.]+)s\s*\|\s*wall\s*([0-9.]+)s", line)
            if m_dec:
                last_decode_cpu = float(m_dec.group(1))
                continue
                
            # RUN: variant=4c   cpu= 7.1119s wall= 7.4153s throughput=  784977 msg/s words/msg=288.6 major_gcs=3
            m_run = re.search(r"RUN:\s+variant=(\S+)\s+cpu=\s*([0-9.]+)s\s+wall=\s*([0-9.]+)s\s+throughput=\s*([0-9.]+)\s+msg/s\s+words/msg=\s*([0-9.]+)\s+major_gcs=(\d+)", line)
            if m_run and current_section:
                if skip_next_run:
                    skip_next_run = False
                    continue
                var, cpu, wall, tp, words, gc = m_run.groups()
                target_dict = dense_data if current_section == "dense" else demo_data
                target_dict[var]["cpu"].append(float(cpu))
                target_dict[var]["wall"].append(float(wall))
                target_dict[var]["decode_cpu"].append(last_decode_cpu)
                target_dict[var]["throughput"].append(float(tp))
                target_dict[var]["words"].append(float(words))
                target_dict[var]["gc"].append(int(gc))
                
    return dense_data, demo_data, parity

def compute_stats(values):
    if not values:
        return 0.0, 0.0
    arr = np.array(values)
    med = float(np.median(arr))
    q75, q25 = np.percentile(arr, [75, 25])
    iqr = float(q75 - q25)
    return med, iqr

def print_table(title, data, parity, rows_order, is_dense=True):
    print("=" * 125)
    print(title)
    print("=" * 125)
    
    base_5a_med = compute_stats(data.get("5a", {}).get("cpu", []))[0]
    base_5b_med = compute_stats(data.get("5b", {}).get("cpu", []))[0]
    
    candidates = [x for x in [base_5a_med, base_5b_med] if x > 0.0]
    fastest_baseline_cpu = min(candidates) if candidates else None
    fastest_baseline_name = "5b" if base_5b_med == fastest_baseline_cpu else "5a"
    
    header = f"{'Row':<6} | {'Variant Description':<38} | {'Reps':<5} | {'Median CPU':<11} | {'IQR CPU':<9} | {'Throughput':<14} | {'E2E CPU':<10} | {'Tax vs Base':<11} | {'Parity':<8}"
    print(header)
    print("-" * 133)
    
    descriptions = {
        "1": "machine ints; FMapAVL; boxed compare",
        "2": "Inline Projections in Extraction",
        "3a": "Native Maps + List Queue",
        "3b": "Native Maps + O(S) Queue Delegation",
        "4a": "AVL Tree Queue (Unguarded)",
        "4b": "AVL Tree Queue (Guarded)",
        "4c": "Extracted List Queue (Reference)",
        "5a": "Hand-written OCaml (O(n) Shift)",
        "5b": "Hand-written OCaml (O(S) Prefix)",
        "5c": "Hand-written OCaml (AVL Tree)",
        "6": "Historical OCaml (Shift Bug)"
    }
    
    for r in rows_order:
        stats = data.get(r)
        if not stats or not stats["cpu"]:
            continue
            
        n_reps = len(stats["cpu"])
        med_cpu, iqr_cpu = compute_stats(stats["cpu"])
        med_dec, _ = compute_stats(stats["decode_cpu"])
        med_tp, _ = compute_stats(stats["throughput"])
        e2e_cpu = med_cpu + med_dec
        
        tax_str = "1.00x (ref)" if r == fastest_baseline_name else "-"
        if fastest_baseline_cpu and med_cpu > 0:
            ratio = med_cpu / fastest_baseline_cpu
            tax_str = f"{ratio:5.2f}x"
            
        par_status = parity.get(r, {}).get("status", "N/A") if is_dense else "N/A"
        desc = descriptions.get(r, "Unknown")
        print(f"{r:<6} | {desc:<38} | {n_reps:<5} | {med_cpu:7.4f}s    | {iqr_cpu:6.4f}s   | {med_tp:9.0f} msg/s  | {e2e_cpu:7.4f}s  | {tax_str:<11} | {par_status:<8}")
        
    print("-" * 133)
    if fastest_baseline_cpu:
        print(f"Reference Fair Baseline: Row {fastest_baseline_name} ({fastest_baseline_cpu:.4f}s user CPU)")
        if "4a" in data and data["4a"]["cpu"]:
            med_4a = compute_stats(data["4a"]["cpu"])[0]
            print(f"Verified Tree Unguarded (4a) vs Baseline ({fastest_baseline_name}): {med_4a/fastest_baseline_cpu:.3f}x ({fastest_baseline_cpu/med_4a:.2f}x speedup)")
        if "4b" in data and data["4b"]["cpu"]:
            med_4b = compute_stats(data["4b"]["cpu"])[0]
            print(f"Verified Tree Guarded (4b) vs Baseline ({fastest_baseline_name}): {med_4b/fastest_baseline_cpu:.3f}x ({(med_4b-fastest_baseline_cpu)/fastest_baseline_cpu*100:+.1f}% overhead)")
        if "4a" in data and "4b" in data and data["4a"]["cpu"] and data["4b"]["cpu"]:
            med_4a = compute_stats(data["4a"]["cpu"])[0]
            med_4b = compute_stats(data["4b"]["cpu"])[0]
            print(f"Dynamic Guard Overhead (4b vs 4a): {(med_4b - med_4a)/med_4a*100:+.1f}% ({med_4b/med_4a:.3f}x)")
        if "4a" in data and "5c" in data and data["4a"]["cpu"] and data["5c"]["cpu"]:
            med_4a = compute_stats(data["4a"]["cpu"])[0]
            med_5c = compute_stats(data["5c"]["cpu"])[0]
            print(f"Like-for-like Tree Extraction Tax (4a vs 5c): {med_4a/med_5c:.3f}x")
        if "4c" in data and "5a" in data and data["4c"]["cpu"] and data["5a"]["cpu"]:
            med_4c = compute_stats(data["4c"]["cpu"])[0]
            med_5a = compute_stats(data["5a"]["cpu"])[0]
            print(f"Like-for-like List Extraction Tax (4c vs 5a): {med_4c/med_5a:.3f}x")
    print("=" * 125 + "\n")

def main():
    if len(sys.argv) < 2:
        print(f"Usage: {sys.argv[0]} <log_file>")
        sys.exit(1)
        
    log_file = sys.argv[1]
    dense_data, demo_data, parity = parse_log(log_file)
    rows_order = ["1", "2", "3a", "3b", "4a", "4b", "4c", "5a", "5b", "5c", "6"]
    
    print_table("TABLE 2 (PRIMARY): FULL-DEPTH AAPL ABLATION (output_dense.bin, 5,582,652 msgs, 5 Rotated Repetitions)",
                dense_data, parity, rows_order, is_dense=True)
                
    if any(demo_data[r]["cpu"] for r in rows_order):
        print_table("CONTINUITY BENCHMARK: AAPL DEMO DATASET (demo_output.bin, 492,059 msgs, 5 Rotated Repetitions)",
                    demo_data, parity, rows_order, is_dense=False)

if __name__ == "__main__":
    main()
