# Comparing VMS with hftbacktest

[hftbacktest](https://github.com/nkaz001/hftbacktest) (MIT, Rust core with Python bindings) is an open-source backtester. It can reconstruct the order book from Level-3 market-by-order data and has a FIFO queue model that tracks every resting order. That makes it an independent, unverified engine for the same workload as VMS.

## Tools added to VMS

- `scripts/export_hftbacktest.py`: converts any VMS dense binary day (`.bin`/`.tvms`) into hftbacktest's event format (`.npz`, one array named `data`). It needs only numpy; numba makes it faster. Prices stay in VMS integer units, so use `tick_size(1.0)` and `lot_size(1.0)`.
  - Submit → `ADD_ORDER`.
  - Partial cancel → `MODIFY_ORDER` to the remaining size.
  - Delete → `CANCEL_ORDER`.
  - Visible execution → `FILL`, then `MODIFY_ORDER`/`CANCEL_ORDER`.
  - Hidden execution → `TRADE`.
  - Cross and halt are dropped.
  - Reductions of unknown orders can't be represented (hftbacktest rejects them). They are dropped and counted; they are exactly the messages that fail `ValidMessage`.
- `bench_ablation_head.exe --dump-book-csv <prefix>`: writes the replayed engine's final book as `<prefix>_levels.csv` (side, price, volume, number of orders) and `<prefix>_orders.csv` (side, price, order id, queue position, in arrival order). Any engine variant can be dumped, and the run also performs the usual parity check against row 4c.
- `scripts/compare_hftbacktest.py`: replays a converted day through hftbacktest's `HashMapMarketDepthBacktest` with the L3 FIFO queue model and no strategy, times the replay, and compares every price level and volume with a VMS levels CSV.

**hftbacktest is optional.** Building, installing and running VMS does not need it: nothing in the dune build, `pyproject.toml` or `flake.nix` depends on it. Only `scripts/compare_hftbacktest.py` and the engine-comparison job use it. To reproduce the comparison, install the pinned version into a separate virtual environment (Python ≥ 3.11):

```bash
python3.11 -m venv hbt-venv && hbt-venv/bin/pip install hftbacktest==2.4.4
```

- **Version:** every result here used the PyPI release **hftbacktest 2.4.4**, the wheel the job logs as `hftbacktest: 2.4.4`.
- **Source:** source references, such as the L3 queue model in `hftbacktest/src/backtest/models/queue.rs`, are to commit [`5f3ec40b2afb764e0fea112f941ed85523ef4e88`](https://github.com/nkaz001/hftbacktest/tree/5f3ec40b2afb764e0fea112f941ed85523ef4e88), whose `py-hftbacktest` also declares version 2.4.4.

## Reproduce

```bash
dune build --root . --profile release simulator/bench/bench_ablation_head.exe
./_build/default/simulator/bench/bench_ablation_head.exe --data data/output_dense.bin --variant 4a --dump-book-csv /tmp/vms4a
python scripts/export_hftbacktest.py data/output_dense.bin /tmp/aapl_hbt.npz
python scripts/compare_hftbacktest.py /tmp/aapl_hbt.npz /tmp/vms4a_levels.csv 3
```

## Result: full-depth AAPL day (5,582,652 messages)

Log: `data/logs/hftbacktest_comparison_workstation.log` (hftbacktest 2.4.4; host `edwin-jaynes`, Xeon E5-2630 v4, 2 cores).

- **Book agreement:** at end of day, hftbacktest's book and VMS's agree on every one of the 9,777 price levels (5,767 bid, 4,010 ask): no level is missing on either side and no volume differs. No message had to be dropped.
- **Time:** the hftbacktest replay takes a median 5.38 s of CPU (3 runs). VMS's extracted tree engine (row 4a) takes 5.27 s on the same host. Treat these as level, for three reasons:
  - the runs are unpinned on a shared workstation, not the cluster protocol;
  - hftbacktest keeps two books per event (an exchange-side book with its queue model, and a local one) but computes no per-order queue positions, whereas VMS emits a position delta on every reduction;
  - hftbacktest's replay may include streaming its input from disk, whereas VMS's time excludes decoding.

A paper-quality timing should run both on `saunders-608-22` under the benchmark protocol (pinned core, warm-up, 5 rotated repetitions).

## Same-node comparison of all engines

`scripts/qsub_engine_comparison.sh` times every engine on `saunders-608-22` under one protocol:
- the verified rows 4a, 4b and 4c;
- the hand-written OCaml rows 5a, 5b and 5c;
- the C++ baseline (`tools/cpp_baseline`);
- hftbacktest.

The protocol: one pinned core, inputs copied to node-local disk, one warm-up, then 5 rotated repetitions. Before any timing, the job checks every final book against VMS: the OCaml rows against row 4c, and C++ and hftbacktest level by level against row 4a (`scripts/compare_levels_csv.py`, `scripts/compare_hftbacktest.py`). `scripts/parse_engine_comparison_log.py` prints the median and IQR of CPU time per engine.

Input loading is now outside every engine's timer:
- **C++:** the baseline reads all messages into memory before starting its clock, and reports CPU time as well as wall time. Earlier, its timed loop read the file, which is why it took 1.24 s on `abner-601-2` but 4.93 s on `saunders-608-22` (data on /SAN).
- **hftbacktest:** the replay receives the event array already in memory, instead of the `.npz` path.

A local check on `edwin-jaynes` (one repetition, no container) gave the CPU times below. All books agreed with VMS.

| Engine | CPU time |
|---|---|
| C++ | 1.06 s |
| hftbacktest | 4.6 s |
| 4a | 5.15 s |
| 5c | 5.53 s |
| 5b | 6.26 s |
| 5a | 6.66 s |
| 4b | 7.02 s |
| 4c | 7.03 s |

### Result: `saunders-608-22`, run 1

Log: `data/logs/qsub_engine_comparison_run1.stdout` (SGE job 7645508, 28 Oct 2026, commit 104414c, core 2, Xeon Gold 5118). Before timing, every engine's final book agreed with VMS. The six OCaml rows passed parity against row 4c. C++ and hftbacktest agreed with row 4a on all 9,777 levels (and, for C++, on order counts too). The table gives the median CPU time over 5 rotated repetitions.

| Row | Engine | Median CPU | IQR | Throughput | vs hftbacktest | vs 4a |
|---|---|---|---|---|---|---|
| 4a | Verified: AVL tree queue (unguarded) | 4.579 s | 0.068 s | 1.22M msg/s | 1.40x | 1.00x |
| 4b | Verified: AVL tree queue (guarded) | 5.930 s | 0.096 s | 0.94M msg/s | 1.81x | 1.29x |
| 4c | Verified: extracted list queue | 5.812 s | 0.021 s | 0.96M msg/s | 1.77x | 1.27x |
| 5a | Hand-written OCaml: O(n) shift | 5.445 s | 0.036 s | 1.03M msg/s | 1.66x | 1.19x |
| 5b | Hand-written OCaml: O(S) prefix | 5.280 s | 0.059 s | 1.06M msg/s | 1.61x | 1.15x |
| 5c | Hand-written OCaml: AVL tree | 4.700 s | 0.014 s | 1.19M msg/s | 1.43x | 1.03x |
| cpp | C++20 baseline (no queue positions) | 0.806 s | 0.008 s | 6.92M msg/s | 0.25x | 0.18x |
| hbt | hftbacktest 2.4.4 (no queue positions) | 3.276 s | 0.050 s | 1.70M msg/s | 1.00x | 0.72x |

What the table shows:
- **C++ was limited by I/O before.** On the same node it now takes 0.81 s, against 4.93 s when its timed loop read from /SAN. The old 4x gap between `abner-601-2` and `saunders-608-22` was I/O, not the CPU.
- **The OCaml rows match the 22 Oct ablation run.** All six are within about 3% of `qsub_contemporary_benchmark.stdout` (for example, 4a: 4.58 s now against 4.72 s then).
- **hftbacktest's lead over VMS depends on the host.** On the workstation, 4a took 1.11x hftbacktest's time; on this node it takes 1.40x. hftbacktest gains more from the newer CPU than the OCaml engines do.

### Repeat runs 2 and 3

**Run 2** (job 7645909) has no usable timings. SGE suspended it twice (state `s`) while the queue showed load 0.09, then killed it at its 1-hour `h_rt`, which counts suspended time. Its log, `data/logs/qsub_engine_comparison_run2.stdout`, stops in repetition 1. The job's limit is now 3 hours, and each repetition logs the node's load average.

**Run 3** (job 7645910, `data/logs/qsub_engine_comparison_run3.stdout`) was also suspended and resumed. It then completed all 5 repetitions, and every final book again agreed with VMS. Within the run the spread is tight (IQR under 2% of the median for the OCaml rows), but every engine is uniformly slower than in run 1, which points to the node's state, not noise:

| Row | Run 1 median CPU | Run 3 median CPU | Change |
|---|---|---|---|
| 4a | 4.579 s | 4.900 s | +7% |
| 4b | 5.930 s | 6.372 s | +7% |
| 4c | 5.812 s | 6.261 s | +8% |
| 5a | 5.445 s | 5.815 s | +7% |
| 5b | 5.280 s | 5.594 s | +6% |
| 5c | 4.700 s | 5.039 s | +7% |
| cpp | 0.806 s | 0.921 s | +14% |
| hbt | 3.276 s | 3.711 s | +13% |

The ranking is the same in both runs, and the ratios move by under about 6%: 4a takes 1.40x hftbacktest's time in run 1 and 1.32x in run 3; 4a vs 5c is 0.97x in both. Pooling runs 1 and 3 would mix node states.

### Run 4 and the pooled result

**Run 4** (job 7650945, `data/logs/qsub_engine_comparison_run4.stdout`) ran with the 3-hour limit and logged the node's load at each repetition. It was not suspended. The 1-minute load stayed between 0.88 and 1.06, which is the benchmark itself. Every final book again agreed with VMS. Its medians are within 0.2–2.6% of run 1's, so run 3 is the outlier.

Pooled over runs 1 and 4 (the two unsuspended runs; 10 repetitions per engine):

| Row | Engine | Median CPU | IQR | Throughput | vs hftbacktest | vs 4a |
|---|---|---|---|---|---|---|
| 4a | Verified: AVL tree queue (unguarded) | 4.593 s | 0.062 s | 1.22M msg/s | 1.38x | 1.00x |
| 4b | Verified: AVL tree queue (guarded) | 5.918 s | 0.106 s | 0.94M msg/s | 1.78x | 1.29x |
| 4c | Verified: extracted list queue | 5.864 s | 0.097 s | 0.95M msg/s | 1.77x | 1.28x |
| 5a | Hand-written OCaml: O(n) shift | 5.480 s | 0.120 s | 1.02M msg/s | 1.65x | 1.19x |
| 5b | Hand-written OCaml: O(S) prefix | 5.306 s | 0.049 s | 1.05M msg/s | 1.60x | 1.16x |
| 5c | Hand-written OCaml: AVL tree | 4.707 s | 0.065 s | 1.19M msg/s | 1.42x | 1.02x |
| cpp | C++20 baseline (no queue positions) | 0.807 s | 0.011 s | 6.92M msg/s | 0.24x | 0.18x |
| hbt | hftbacktest 2.4.4 (no queue positions) | 3.321 s | 0.065 s | 1.68M msg/s | 1.00x | 0.72x |

Reproduce with `python scripts/parse_engine_comparison_log.py data/logs/qsub_engine_comparison_run1.stdout data/logs/qsub_engine_comparison_run4.stdout`.

**Work per message is not the same.** The C++ baseline and hftbacktest use the same algorithm. Each keeps a FIFO queue of every order per price level (a `std::vector` in C++, a `VecDeque` in hftbacktest's `L3FIFOQueueModel`, `backtest/models/queue.rs:481`). On a cancel, each walks that queue to find the order and removes it. Neither computes or emits queue positions. VMS also emits a queue-position delta for the orders behind every reduction, so it does strictly more work than either.

Submit from the worktree's `/SAN` path on a host with SGE (the binaries must be built beforehand; see the script header). For variance across jobs, submit several runs, each with its own log, then pool them:

```bash
prev=""
for i in 1 2 3; do
  prev=$(qsub -terse ${prev:+-hold_jid $prev} \
       -o data/logs/qsub_engine_comparison_run$i.stdout -e data/logs/qsub_engine_comparison_run$i.stderr \
       -v ENGINE_CMP_COMMIT=$(git rev-parse --short HEAD) scripts/qsub_engine_comparison.sh)
done
python scripts/parse_engine_comparison_log.py data/logs/qsub_engine_comparison_run*.stdout
```

Each run waits for the previous one (`-hold_jid`). Otherwise several jobs could share the node and all pin to core 2.
