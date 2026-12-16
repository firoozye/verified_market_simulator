# Queue Position from L2, Trained on L3

Branch: `q_research`. Code: `research/queue_position/`, `simulator/bin/queue_labels.ml`,
`simulator/lib/strategies/queue_estimator.ml`.

## 1. Problem

A passive order's fill depends on how much volume is ahead of it at its price.
With order-by-order (L3) data this is exact. Live, many desks see only aggregated
depth (L2), and the position must be estimated.

On L2, three kinds of change happen at your level:

| L2 event | Effect on volume ahead | Known? |
|---|---|---|
| Volume increase (add) | none: new orders join behind you | exact |
| Decrease with a trade print | comes off the front: ahead −= d | exact |
| Decrease without a trade (cancel) | ahead −= d **if** the cancelled order was ahead | **unknown** |

Every L2 queue model is an assumption about that last row: pessimistic (never
ahead), proportional (ahead with probability = fraction of other volume ahead),
optimistic (always ahead). We learn it instead.

## 2. Labels from L3

Every real order submitted during regular hours is a candidate *probe*
(deterministic 1-in-N sample of order ids, joining one of the 5 best levels).
We follow each probe until it fills, is deleted, or the day ends, and record
one row per event at its level: what an L2 observer sees (level volume, change
size, kind, best quotes, distance from the best) and the L3 truth (exact volume
ahead; for cancels, whether the cancelled order was ahead).

Two data findings shaped this (AAPL, full-depth LOBSTER):

1. **Use full-depth files.** LOBSTER level-N files omit messages for prices
   outside the top N levels. Orders that drift out of view are never removed,
   so they sit in reconstructed queues as ghosts. On a 50-level AAPL file, 41%
   of executions appeared not to hit the front of the queue; on full-depth data
   the figure is 0.7%.
2. **Priority is by order id, not by first appearance.** Some orders (notably
   around the opening cross) are displayed after they were entered. On full-depth
   AAPL 2026-08-03, executions hit the lowest-id order at the level 99.3% of the
   time, against 98.0% for first appearance in the file.

Remaining inconsistencies (about 1–2% of trades at a probe's level hit an order
behind it) are counted and reported by the labeller.

Dataset: AAPL 2026-08-03 … 08-07, full depth, 1-in-5 sampling →
988,914 probes and 2,771,816 labelled cancels.

## 3. Estimator

One float per resting order, `A_hat`, updated per L2 event in constant time:

```
join:        A_hat = level volume before joining
add:         remember its size (for size matching); A_hat unchanged
trade:       A_hat -= d
cancel:      A_hat -= p * d,  p = model(features)
own fill:    A_hat = 0
always:      0 <= A_hat <= level volume after the event - own size
```

Features at a cancel (all L2-observable): estimated fraction ahead `A_hat/others`;
**size match** (the cancel size equals an add seen since we joined); volume of
such adds; `d / level volume`; log level volume; distance from best (ticks);
log time since join; best-quote imbalance toward our side; spread; log own size;
round-lot flag.

Models, fastest first: pessimistic / proportional / optimistic rules; binned
lookup table (Beta-smoothed); logistic regression; logistic regression on raw
features plus 64 random Fourier features (RBF kernel); one-hidden-layer MLP with
16 units.

**Training on the estimator's own errors.** Live, `A_hat` is an estimate, so the
features at a cancel depend on the model's earlier decisions. Training on
true positions and running on estimates compounds errors. We roll out with the
proportional rule, train, roll out again with the trained model, retrain on all
features seen so far, and repeat (three passes, DAgger-style).

## 4. Results

Train AAPL 2026-08-03…05, test 08-06…07. Metrics on the test days:

| Model | Brier | Log-loss | Position error, mean (shares) | mean (% of other volume) | p90 (%) | Estimate at own fill (%) |
|---|---|---|---|---|---|---|
| Pessimistic rule | 0.247 | 3.415 | 8.3 | 7.2 | 24.7 | 5.7 |
| Proportional rule | 0.149 | 0.470 | 14.4 | 10.2 | 36.1 | 1.6 |
| Optimistic rule | 0.753 | 10.401 | 19.1 | 12.6 | 50.0 | 0.4 |
| Lookup table (108 cells) | 0.021 | 0.089 | 4.5 | 3.9 | 11.0 | 1.5 |
| Logistic regression (11 features) | 0.021 | 0.094 | 3.6 | 3.1 | 6.4 | 1.8 |
| Logistic + 64 random Fourier features | 0.020 | 0.085 | 4.0 | 3.2 | 7.7 | 1.7 |
| MLP, 16 hidden units | 0.018 | 0.073 | 3.5 | 2.8 | 7.1 | 1.4 |

Test set: 332,590 probes, 840,044 ambiguous cancels, of which 24.7% were ahead of the probe.

- *Brier / log-loss*: probability that a cancel was ahead.
- *Position error*: |A_hat − true ahead| at every event, as a fraction of the
  other volume at the level.
- *Estimate at own fill*: the estimate when the order actually fills (truth is 0).

Pure L2 rules on the same test days (`estimators.py --rules-only`), including the
probabilistic queue models used by L2 backtesters such as hftbacktest
(P(ahead) = f(front) / (f(front) + f(back))):

| Rule | Brier | Mean error (%) | p90 (%) |
|---|---|---|---|
| f(x) = x² | 0.163 | 9.8 | 35.2 |
| f(x) = x³ | 0.172 | 9.6 | 34.8 |
| f(x) = log(1 + x) | 0.134 | 10.4 | 37.0 |

None beats the pessimistic rule on position error.

Observations:

- Only a quarter of cancels at our level are ahead of us. The proportional rule
  over-credits them, and is **worse than the pessimistic rule** on position error
  (10.2% vs 7.2% of other volume).
- Every learned model cuts the Brier score about sevenfold against the best rule
  (0.150 → 0.018–0.021) and position error to about 3%. The 108-cell lookup
  table already gets most of the gain; the 16-unit MLP is best but only modestly.

### Latency (OCaml hot path)

Cluster node `saunders-608-22` (Intel Xeon Gold 5118 @ 2.30 GHz, turbo 3.2 GHz),
one core (`taskset -c 2`), OCaml 5.2.0 built on the cluster
(`scripts/qsub_build_ocaml_cluster.sh`), commit `a565ac4`; three chained qsub
runs (`scripts/qsub_queue_estimator_bench.sh`), each the median of 9
repetitions; table shows the median of the three runs. AAPL 2026-08-06: 943,529
events, 438,590 ambiguous cancels.

| Model | ns per model call | ns per cancel, end to end | Position error (%) |
|---|---|---|---|
| Rules | ≈ 18 (harness floor) | ≈ 225 | 7.2 – 12.0 |
| Lookup table | 57 | 267 | 3.5 |
| Logistic regression | 73 | 289 | 2.9 |
| MLP, 16 hidden | 307 | 534 | 2.4 |
| Logistic + 64 RFF | 3,911 | 4,086 | 2.9 |

*ns per model call*: the model alone on cached feature vectors (includes ≈ 18 ns
of harness: copying 11 features and the call). *End to end*: the whole replay
loop per cancel, including feature computation (three `log1p`) and reading the
event from memory. Run-to-run spread is under 4%. Only cancels at your own
levels call the model.

- Logistic regression is the sweet spot: within 0.5 points of the MLP's error
  at a quarter of its cost, and more accurate than the table.
- The random-feature model is dominated by its 64 `cos` calls and buys nothing
  over plain logistic regression on these features.

### Cross-checks

- **Labels.** The verified-engine labeller (`queue_labels.exe`, VMS queue
  positions) and the Python reference (`--priority arrival`) produce the same
  1,274,682 rows on AAPL 2026-08-06. Every cancel label agrees (100%); level
  volumes, best quotes and change sizes agree exactly; volume ahead differs on
  129 rows from 30 probes (0.02%), where the Python reference tracks volume ahead
  incrementally and VMS reads it from the queue. VMS is the reference.
- **Estimator.** Python (`estimators.py`) and OCaml (`queue_estimator.ml`), run
  with the same saved parameters on 2026-08-06, give identical position errors
  for all seven models to the reported precision.

## 5. Beyond AAPL: level-10 data and the universality study

**Level-10 mode, validated.** `lobster_labels.py --orderbook FILE --levels 10`
labels LOBSTER level-10 pairs: level volumes and quotes come from the orderbook
file, orders never seen being submitted are ahead of every probe, and a probe is
censored (row kind `W`) the moment its price leaves the visible window, after
which events at its level are no longer recorded. Validation on AAPL 2026-08-06
truncated to 10 levels (`truncate_lobster.py`): the same 173,257 probes join,
7,324 are censored, every cancel label on the 1,117,595 surviving rows matches
full depth (100%), and volume ahead matches on 99.999% of rows. Level-10 labels
cover 82% of the full-depth cancels. Censoring drops longer-lived probes, so
errors on level-10 labels are lower (logistic 2.45% vs 2.85%, MLP 2.08% vs
2.44%); compare tickers on level-10 labels only.

**FIFO is not universal (phi).** Trade rows now carry a label: 1 if the
executed order was ahead of the probe, 0 if behind. Its mean is the share of
visible trades taken from ahead (the phi of a theta/phi queue rule). AAPL:
about 0.98; F (large tick, ~$13) pilot: 0.94; LLY (~$1,000): 1.00.

**Theta/phi rules on AAPL** (`estimators.py --theta-phi-grid`, test days):
phi = 1 is best for every theta; the best constant rule is theta = 0, phi = 1
(7.2%); phi = 0 leaves 17% of the queue estimated ahead at the moment the order
fills. All are beaten by the learned models (2.8%).

**Universality pipeline.** `label_archive.sh` labels a level-10 `.7z` archive
one day at a time (extract to scratch, label, gzip, delete);
`universality.py` compares, per ticker on later test days: the rules, a
per-stock model, the AAPL model transferred unchanged, and one pooled model,
plus spread, level volume, share of cancels ahead and phi. Cluster jobs:
`scripts/qsub_queue_labels_l10.sh` (array, one task per ticker in
`tickers_l10.txt`) then `scripts/qsub_queue_universality.sh`.

Pilot (F and LLY, 2 training days, 1 test day; a test of the pipeline, not a
result): F has 15k-share levels, 24% of cancels ahead, phi 0.94, proportional
rule 18.7% error, per-stock MLP 3.4%, AAPL MLP 4.4%; LLY has 43-share levels,
a 68-tick spread, 56% of cancels ahead, phi 1.0, and every method within 1-4%.

## 6. Futures: ES (CME, Databento MBO)

Only order-level futures data gives queue truth; the ZN, FGBL, FBTP and FOAT
files are synthetic L2 (`data/CATALOG.md`). ES 2025-03-03 MBO, labelled with the
verified VMS labeller (22.5M messages, none rejected by the guard), probes
sampled 1 in 50 during 14:30–21:00 UTC (09:30–16:00 ET). Train: probes joining
before 17:45 UTC; test: after (64,632 probes, 959,982 cancels). Tick features in
ES ticks (0.25). Job: `scripts/qsub_queue_futures.sh`.

Market: about 35 contracts per level, spread 1.07 ticks, **12% of cancels
ahead** of the probe (AAPL 25%), phi 0.98.

| Model | Mean error (%) | p90 (%) |
|---|---|---|
| Pessimistic (theta = 0, phi = 1) | 8.2 | 21.4 |
| Power x³ | 11.4 | 31.1 |
| Proportional | 16.8 | 41.7 |
| Log | 17.9 | 44.9 |
| Optimistic | 22.2 | 55.0 |
| ES-trained: table / logistic / MLP | 6.1 / 6.8 / 5.2 | 15.4 / 17.5 / 13.7 |
| AAPL models unchanged: table / logistic / MLP | 5.8 / 5.2 / 5.9 | 14.5 / 13.4 / 15.5 |

- The learned models beat every rule, but by less than on AAPL (best rule
  8.2% vs 5.2%, against 7.2% vs 2.8%): with only an eighth of cancels ahead,
  pessimism is already close.
- The AAPL models transfer to a large-tick future unchanged as well as an
  ES-trained model does, with the caveat of half a day of ES training data.
- phi = 0 is far worse at fill time: the estimate still shows 49% of the queue
  ahead when the order fills (phi = 1: 25%).

One day of one contract: a first data point, not a conclusion.

## 7. Universality across 34 US stocks

Level-10 LOBSTER, March–June 2026; per stock the first 20 trading days train,
the next 10 test. Labels in level-10 (censoring) mode; errors are mean
|A_hat − A| as % of other volume at the level, on test days. Cluster jobs:
`scripts/qsub_queue_labels_l10.sh`, `scripts/qsub_queue_universality.sh`
(four stages). Merged table: `results/l10_universality/universality.csv`.

Three models per stock: **own** (trained on that stock), **AAPL** (the
full-depth AAPL models from section 4, unchanged) and **pooled** (one model on
a sample from all 34). Medians by tick regime (mean spread in ticks):

| Group | n | phi | cancels ahead | level volume | Pessimistic | Proportional | own logistic / MLP | AAPL logistic / MLP | pooled logistic / MLP |
|---|---|---|---|---|---|---|---|---|---|
| Large tick (< 1.5) | 7 | 0.89 | 30% | 1,616 | 8.0 | 12.7 | 6.0 / 4.4 | 5.0 / 4.7 | 5.8 / 5.7 |
| Mid (1.5–5) | 11 | 0.97 | 34% | 229 | 6.5 | 9.3 | 4.3 / 3.7 | 3.6 / 3.3 | 4.7 / 3.6 |
| Small tick (> 5) | 16 | 1.00 | 47% | 109 | 4.5 | 5.5 | 2.1 / 1.6 | 2.3 / 1.6 | 2.3 / 1.6 |
| All | 34 | | | | 5.7 | 7.2 | 2.8 / 2.4 | 3.0 / 2.4 | 2.9 / 2.4 |

Findings:

1. **Learned beats every rule on every stock.** The best learned model beats
   the better of the two rules on 34 of 34 stocks, by a median factor of 2.2
   (range 1.3 to 4.0).
2. **One model is enough.** The AAPL models, unchanged, match or beat the
   stock's own model on 26 of 34 stocks (median 6.6% lower error); the pooled
   model is within 2.7% of the own model (median). Per-stock training buys
   little; the features already carry what differs between stocks.
3. **Tick size sets the difficulty.** Errors fall from large-tick to
   small-tick names (correlation of best error with log spread −0.72), and the
   share of cancels that were ahead rises from about 30% to about 50%
   (correlation with log spread 0.90).
4. **FIFO weakens in large-tick names.** phi (share of visible trades at the
   probe's price that hit an order ahead of it) is about 1.0 for small-tick
   stocks but 0.81–0.95 for large-tick ones (BAC 0.81, PFE 0.85). The
   estimator assumes phi = 1 for trades, so large-tick names leave room for
   improvement: learn phi as well as theta. Lower phi goes with higher error
   (correlation −0.75).
5. **Pessimistic beats proportional on 33 of 34 stocks** (LLY is the
   exception).

Caveats: own models train on 20 days of level-10 labels (censoring removes
longer-lived probes); the AAPL models were trained on 5 full-depth days. Test
errors on level-10 labels are slightly lower than full depth would give (see
section 5), equally for all models. The low phi in large-tick names deserves a
check against full-depth data before it is read as exchange behaviour.

## 8. Benchmark: Databento's probabilistic power-law model

Databento's documentation example ("queue-position", ES, MBP-10 vs MBO) sets
P(cancel ahead) = x^(1/(1+k)) at queue fraction x, with k = −0.8 and −0.95
(exponents 5 and 20), treats every depth decrease, trades included, as a
possible cancel, and reports the median of 100 random simulations; it is
illustrated on a single order. `estimators.py --databento-benchmark`
(`scripts/qsub_queue_databento_bench.sh`, cluster job 7818100, commit 6b7d7f6)
runs it on our test days as published (Monte Carlo median, 25 simulations), as
an expectation, with trades taken from the front, and with k tuned on our
training days. Mean position error (% of other volume):

| Model | AAPL (test 08-06/07) | ES (test after 17:45 UTC) |
|---|---|---|
| Databento as published, k = −0.8 | 8.0 | 7.8 |
| Databento as published, k = −0.95 | 7.8 | 10.3 |
| Trades from the front, k = −0.8 | 8.0 | 5.7 |
| k tuned on training days | 7.2 (k = −0.99) | 5.7 (k = −0.8) |
| Pessimistic rule | 7.2 | 8.2 |
| Learned, best (MLP 16) | **2.8** | **5.2** |

- On AAPL the tuned exponent runs to the pessimistic limit (k → −1): no power
  law beats "cancels are never ahead".
- On ES the power law with trades from the front (5.7%) clearly beats
  pessimism (8.2%) and comes close to the learned models (5.2%): with only 12%
  of cancels ahead, a steep power law is a good description.
- Treating trades as cancels, as the published example does, costs 2–5 points
  on ES: trade prints should be taken from the front.
- The learned models are best on both.

## 9. Summary: what is predicted, and every model compared

**Ground truth.** Two levels:

1. *Training label.* For every ambiguous cancel at a probe's price (level size
   drops with no trade), the label is 1 if the cancelled order was ahead of the
   probe in the queue and 0 if it was behind, known exactly from L3 order
   identities and priority. Models output P(cancel was ahead); the **Brier
   score** is the mean squared error of that probability.
2. *Evaluated quantity: queue position.* The estimator turns those
   probabilities into a running estimate of the volume ahead of the order. The
   truth is the exact volume ahead from L3. **Mean position error** is
   |estimated − true volume ahead| divided by the other volume at the level,
   averaged over every event while the order rests; p90 is its 90th
   percentile.

**All models.** Errors in % of the other volume at the level, on test data.
AAPL: full depth, test 08-06/07. ES: 2025-03-03, test after 17:45 UTC. 34
stocks: median across stocks, level-10 data. Blank: not run in that setting.

| Model | AAPL mean | AAPL p90 | AAPL Brier | ES mean | ES p90 | ES Brier | 34 stocks |
|---|---|---|---|---|---|---|---|
| *Fixed rules* | | | | | | | |
| Pessimistic (theta = 0, phi = 1) | 7.2 | 24.7 | 0.247 | 8.2 | 21.4 | 0.123 | 5.7 |
| Proportional | 10.2 | 36.1 | 0.149 | 16.8 | 41.7 | 0.095 | 7.2 |
| Optimistic | 12.6 | 50.0 | 0.753 | 22.2 | 55.0 | 0.877 | |
| Power x² (hftbacktest-style) | 9.8 | 35.2 | 0.163 | 13.5 | 35.1 | 0.099 | |
| Power x³ (hftbacktest-style) | 9.6 | 34.8 | 0.172 | 11.4 | 31.1 | 0.102 | |
| Log (hftbacktest-style) | 10.4 | 37.0 | 0.134 | 17.9 | 44.9 | 0.096 | |
| *Databento power law* | | | | | | | |
| As published, k = −0.8 | 8.0 | 25.8 | – | 7.8 | 19.4 | – | |
| As published, k = −0.95 | 7.8 | 26.7 | – | 10.3 | 25.6 | – | |
| k tuned, trades from the front | 7.2 | 24.7 | 0.122 | 5.7 | 14.2 | 0.064 | |
| *Learned, trained on the same market* | | | | | | | |
| Lookup table (108 cells) | 3.9 | 11.0 | 0.021 | 6.1 | 15.4 | 0.055 | 3.4 |
| Logistic regression | 3.1 | 6.4 | 0.021 | 6.8 | 17.5 | 0.055 | 2.8 |
| Logistic + 64 random features | 3.2 | 7.7 | 0.020 | 6.2 | 16.4 | 0.053 | |
| MLP (16 hidden) | **2.8** | 7.1 | **0.018** | **5.2** | **13.7** | **0.051** | **2.4** |
| *Learned, AAPL model applied unchanged* | | | | | | | |
| Lookup table | | | | 5.8 | 14.5 | 0.064 | 3.1 |
| Logistic regression | | | | 5.2 | 13.4 | 0.064 | 3.0 |
| MLP (16 hidden) | | | | 5.9 | 15.5 | 0.067 | 2.4 |
| *Learned, pooled over 34 stocks* | | | | | | | |
| Lookup table | | | | | | | 3.6 |
| Logistic regression | | | | | | | 2.9 |
| MLP (16 hidden) | | | | | | | 2.4 |

The Monte Carlo versions of Databento's model output a median position, not a
probability per cancel, so they have no Brier score.

## 10. Fills: trade prints at the order's price

Every print at the order's price is either a visible trade (it executed an
order at that price, ahead of or behind ours) or a hidden execution (row kind
H, a print that consumes no displayed queue). The labeller records both; for
visible trades the label is 1 if the executed order was ahead of the probe.

**Where hidden executions happen.** On AAPL 2026-08-06, 90% of hidden
executions (92% of their volume) are inside the spread, at prices where no
displayed order rests; only 4.7% are at the best bid or ask. They are a third
of all executions but rarely touch a queue.

**Print models.** With the AAPL cancel model (MLP) fixed, every print at the
order's price is decided by a print model, P(print came from ahead), under an
event-level feed (each print can be matched to a depth decrease) or a
conflated one (it cannot). Compared: the current estimator (hidden prints
unseen, visible trades from the front), phi = 1, 0.5, 0 on every print, phi
tuned on training days, the depth-match rule (event feed), and learned
logistic and MLP print models. `scripts/qsub_queue_prints.sh`, jobs 7818697 and
7819243–6. AAPL: full depth, train 08-03..05, test 08-06/07. Others: level 10,
first 10 days train, next 5 test. Mean position error (%), event-level feed:

| Market | Prints from ahead | Current | phi = 1 | phi = 0 | Best phi | Depth match | Learned MLP |
|---|---|---|---|---|---|---|---|
| AAPL | 0.97 | 2.83 | 2.83 | 3.26 | 2.83 (1) | 2.83 | 2.83 |
| BAC | 0.75 | 3.89 | 3.91 | 3.83 | 3.83 (0) | 3.89 | **3.69** |
| PFE | 0.83 | 4.34 | 4.35 | 4.38 | 4.35 (1) | 4.34 | **4.14** |
| KO | 0.84 | 4.46 | 4.48 | 4.56 | 4.48 (1) | 4.46 | **4.34** |
| INTC | 0.85 | 4.13 | 4.15 | 4.51 | 4.15 (1) | 4.13 | **4.02** |
| NKE | 0.88 | 5.14 | 5.15 | 5.41 | 5.15 (1) | 5.14 | **5.09** |
| F | 0.89 | 7.41 | 7.44 | 7.55 | 7.44 (1) | 7.41 | **7.29** |
| CSCO | 0.92 | 4.72 | 4.73 | 5.23 | 4.73 (1) | 4.72 | **4.69** |

Conflated feed (prints not matched to depth): learned MLP 2.84, 3.71, 4.15,
4.36, 4.05, 5.10, 7.30, 4.72 in the same order; within 0.03 points of the
event-level feed.

- For BAC, where only 75% of prints at the order's price come from ahead, the
  best fixed rule is **phi = 0** (fill only when the price trades through),
  matching practitioners' experience with Treasury futures.
- The learned print model helps exactly where phi < 1: about 5% lower error
  for BAC and PFE, 2–3% for KO, INTC and F, nothing for AAPL.
- Gains are modest because prints are few compared with cancels at the
  order's level; the cancel model carries most of the accuracy.
- It survives conflation: matching prints to depth changes adds almost
  nothing, so the model works on feeds that report trades separately.

**Caveat on low phi.** In BAC, 15% of the visible trades that hit an order
behind the probe occur while the probe is estimated to be at the front, which
strict price-time priority does not allow. Part of the low phi of large-tick
names may come from the order-id priority assumption or level-10 censoring;
full-depth data for one large-tick stock would settle it.

## 11. Queue position or fills? What an order manager needs

**Why queue position is the target.** Whether an order fills depends on the
order manager: when it pulls, re-prices or re-queues, and which order types it
uses. Fill prediction on historical orders silently embeds their owners'
management. Queue position is the strategy-independent state every manager
decides from, so it is the primary metric; fills are a secondary,
manager-specific check.

**Accuracy where decisions are made.** Error by the order's true position (%
of the other volume; in brackets the bias, > 0 meaning the model thinks more
is ahead than really is):

| True position | AAPL share of time | Pessimistic | Proportional | Learned MLP | ES share of time | Pessimistic | Proportional | Learned MLP |
|---|---|---|---|---|---|---|---|---|
| Front 10% | 40% | 12.5 (+12.5) | 3.3 (+2.9) | **2.2** (+2.1) | 20% | 7.2 (+6.9) | 3.3 (−2.5) | **2.9** (−0.3) |
| 10–25% | 6% | 9.8 (+9.7) | 9.5 (−4.7) | **3.3** (+0.8) | 19% | 10.4 (+10.2) | 13.8 (−13.5) | **6.3** (−3.7) |
| 25–50% | 10% | 8.2 (+8.2) | 14.3 (−11.2) | **3.6** (−0.9) | 23% | 11.0 (+10.8) | 24.0 (−23.7) | **7.1** (−3.8) |
| Back half | 44% | **1.7** (+1.6) | 14.7 (−14.2) | 2.3 (−1.8) | 38% | 5.9 (+5.7) | 20.8 (−20.5) | **4.7** (−2.5) |

AAPL 2026-08-06 with the AAPL models; ES test half with the ES models. The
learned model is the most accurate near the front, where managers act, and in
every zone except AAPL's back half (where assuming no cancels ahead is nearly
right). The proportional rule over-credits advancement in mid-queue by 11–24%.

**Cancel × print model grid** (`--combos`, jobs 7819649 and 7819933): five
cancel models × five print rules, scored on position and on fill prediction.
Fill prediction replays each order without its own fills; a simulated fill
occurs when prints take more from ahead than the estimated volume ahead, or on
a trade-through (the only way phi = 0 fills).

| Market | Best deterministic position | Best learned position | phi = 0 fill F1 (recall) | Proportional fill F1 | Learned fill F1 |
|---|---|---|---|---|---|
| AAPL | 7.23 | **2.83** | 0.81 (0.69) | 0.980 | **0.983** |
| BAC | 6.53 | **3.69** | 0.64 (0.47) | 0.860 | **0.864** |
| CSCO | 7.92 | **4.69** | 0.68 (0.52) | **0.942** | 0.921 |
| F | 8.66 | **7.29** | 0.41 (0.26) | 0.898 | **0.916** |
| INTC | 8.86 | **4.02** | 0.61 (0.44) | **0.902** | 0.892 |
| KO | 6.92 | **4.34** | 0.69 (0.54) | **0.894** | 0.884 |
| NKE | 7.94 | **5.09** | 0.70 (0.54) | **0.933** | 0.914 |
| PFE | 7.55 | **4.14** | 0.51 (0.35) | 0.882 | **0.888** |
| ES | 10.66 | **5.13** | 0.49 (0.33) | **0.932** | 0.913 |

- **Queue position:** the learned models are best in every market, by 1.2–2.6×.
- **phi = 0 under-predicts fills badly:** near-perfect precision but it misses
  31–74% of real fills (ES: two thirds).
- **Fill F1 is a near tie between learned and proportional;** proportional's
  over-crediting of cancels raises its recall under this one fill rule. That is
  a property of the fill rule, which belongs to the order manager, not of
  better queue knowledge.

Next for order managers: calibrated uncertainty for the volume ahead
(quantiles, so a manager can compute its own P(fill)), and simulating a
specific manager's pull/re-quote rules with ghost orders against the true
queue.

## 12. Variable importance

Job 7855428 (`scripts/qsub_queue_importance.sh`): for AAPL, ES and BAC, the MLP
is retrained eleven times, each time with one feature held constant (2 passes,
300k cancels), and scored on queue position on the test days; plus response
curves of the trained MLP and a deterministic two-constant size-match rule.

| Position error (%) | AAPL | ES | BAC |
|---|---|---|---|
| Full model (MLP, 11 features) | 3.1 | 6.0 | 4.4 |
| without size match | **+3.6** | **+1.8** | **+2.8** |
| without time since joining | +0.4 | +0.6 | +0.6 |
| without cancel size / queue | −0.2 | +1.2 | +0.9 |
| without volume added behind | −0.1 | +0.7 | 0.0 |
| without estimated fraction ahead | +0.1 | −0.6 | 0.0 |
| other six features | ±0.2 | ±1.2 | ±0.2 |
| Size-match rule (two constants) | 3.1 | 7.6 | 6.5 |
| Best fixed rule | 7.2 | 8.2 | 6.5 |

Changes within about ±0.2 points (±1.2 on ES, trained on half a day) are
retraining noise. (The full-model errors differ slightly from section 4,
which used 3 training passes.)

- **Size match first everywhere:** without it the error roughly doubles.
- **Time since joining second everywhere.** Cancel size matters for ES and BAC.
- **Response curves** (`fig_response_curves.pdf` in the talk): size-matched
  cancels are almost always behind the order (observed 2–8% ahead), unmatched
  ones mostly ahead (83–95%); the fixed rules are a single curve between the
  two. On ES, 92% of cancels are matched and their curve is close to
  Databento's x⁵, which explains that rule's strength on ES.
- **A two-constant size-match rule** (P = 0.03 if matched, 0.95 if not, on
  AAPL) equals the MLP on AAPL (3.12 vs 3.08) with no model call at all; on ES
  and BAC the learned refinements are worth 1.6–2.1 points.

## 13. Next

- Learn phi (trades from ahead) as well as theta, for large-tick names.
- Check the low phi of large-tick names on full-depth data.
- Real vendor L2 (snapshot sampling) instead of L2 rebuilt from L3.
- Fill-probability calibration and the P&L of a passive strategy driven by each estimator.
