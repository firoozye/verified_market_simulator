#!/usr/bin/env python3
"""Replay a converted VMS day through hftbacktest's Level-3 backtester and compare its
final book with VMS's.

Usage: python compare_hftbacktest.py <day.npz> <vms_levels.csv> [reps]

The backtester runs with no strategy: it only elapses through the feed, so the work is
book reconstruction (exchange-side HashMapMarketDepth + L3 FIFO queue model, and the
local-side depth). Prices are in VMS integer units (tick_size = 1, lot_size = 1).
The event array is loaded into memory once, before any timing, so the timed replay
excludes reading the .npz from disk (as VMS's timing excludes decoding).
"""
import csv
import resource
import sys
import time

import numpy as np
from numba import njit

from hftbacktest import BacktestAsset, HashMapMarketDepthBacktest


def build(events):
    asset = (
        BacktestAsset()
        .data([events])
        .linear_asset(1.0)
        .constant_order_latency(0, 0)
        .l3_fifo_queue_model()
        .no_partial_fill_exchange()
        .trading_value_fee_model(0.0, 0.0)
        .tick_size(1.0)
        .lot_size(1.0)
    )
    return HashMapMarketDepthBacktest([asset])


@njit
def replay(hbt):
    # one-hour steps; elapse returns 1 at the end of the data
    while hbt.elapse(3_600_000_000_000) == 0:
        pass
    return hbt.current_timestamp


@njit
def read_levels(hbt, prices, out_bid, out_ask):
    depth = hbt.depth(0)
    for i in range(prices.shape[0]):
        out_bid[i] = depth.bid_qty_at_tick(prices[i])
        out_ask[i] = depth.ask_qty_at_tick(prices[i])


def cpu():
    r = resource.getrusage(resource.RUSAGE_SELF)
    return r.ru_utime + r.ru_stime


def main():
    npz, vms_csv = sys.argv[1], sys.argv[2]
    reps = int(sys.argv[3]) if len(sys.argv) > 3 else 3
    with np.load(npz) as f:
        events = f["data"]
    prices = np.unique(events["px"].astype(np.int64))

    timings = []
    for r in range(reps + 1):  # first run compiles the njit functions; not timed
        hbt = build(events)
        c0, w0 = cpu(), time.perf_counter()
        replay(hbt)
        c1, w1 = cpu(), time.perf_counter()
        if r == 0:
            bid = np.zeros(len(prices)); ask = np.zeros(len(prices))
            read_levels(hbt, prices, bid, ask)
        else:
            timings.append((c1 - c0, w1 - w0))
        hbt.close()

    hbt_levels = {}
    for p, b, a in zip(prices, bid, ask):
        if b > 0:
            hbt_levels[("bid", int(p))] = int(round(b))
        if a > 0:
            hbt_levels[("ask", int(p))] = int(round(a))

    vms_levels = {}
    with open(vms_csv) as fh:
        for row in csv.DictReader(fh):
            vms_levels[(row["side"], int(row["price"]))] = int(row["volume"])

    only_vms = set(vms_levels) - set(hbt_levels)
    only_hbt = set(hbt_levels) - set(vms_levels)
    diff_vol = [k for k in set(vms_levels) & set(hbt_levels) if vms_levels[k] != hbt_levels[k]]
    print(f"levels: vms={len(vms_levels)} hftbacktest={len(hbt_levels)} "
          f"only_vms={len(only_vms)} only_hbt={len(only_hbt)} volume_mismatch={len(diff_vol)}")
    for k in sorted(only_vms)[:5]:
        print("  only in VMS:", k, vms_levels[k])
    for k in sorted(only_hbt)[:5]:
        print("  only in hftbacktest:", k, hbt_levels[k])
    for k in sorted(diff_vol)[:5]:
        print("  volume differs:", k, "vms", vms_levels[k], "hbt", hbt_levels[k])
    for i, (c, w) in enumerate(timings, 1):
        print(f"RUN: hftbacktest rep={i} cpu={c:.3f}s wall={w:.3f}s")
    cs = sorted(c for c, _ in timings)
    print(f"MEDIAN: cpu={cs[len(cs) // 2]:.3f}s over {len(cs)} reps")


if __name__ == "__main__":
    main()
