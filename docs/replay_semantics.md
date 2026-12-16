# Replay Semantics Specification

This note specifies the exact operational rules governing limit order book reconstruction and historical feed replay in the **Verified Market Simulator (VMS)**.

## 1. Ingestion Scope & Canonical Event Coverage
- **LOBSTER Ingestion (`simulator/lib/data/preprocessor.ml`):** Parses raw LOBSTER message and opening orderbook CSVs, constructs `Canonical_event` records carrying extracted `Provenance.v` lineage chains (`Synthesized` for opening snapshot orders, `Observed` with byte offsets for feed messages), writes the dense `.tvms` binary stream, and optionally emits a `.jsonl` canonical audit log (`-canonical-out`).
- **CME / Databento MBO Conversion (`scripts/convert_databento_mbo.py`):** Converts Databento MBO records directly into `.tvms` binary streams via an external Python script; this path does not currently emit `Canonical_event` records or provenance chains.

## 2. Event Ordering & Timestamp Tie-Breaking
- **Stream-Order Authority:** Messages are processed strictly in the sequential order they appear in the input stream (`Tvms.iter_messages`). The engine never re-sorts messages by timestamp.
- **Timestamp Ties:** Multiple events sharing an identical `time_ns` value are resolved deterministically by their arrival index in the file. Inside each price level, the size-augmented AVL queue (`SizeAugmentedQueue.v`) assigns a strictly increasing `next_seq` key on insertion, preserving FIFO arrival priority (`TimePriority.v`).
- **Timestamp Monotonicity:** Non-monotonic timestamps (`time_ns < prev_time_ns`) are counted as `timestamp_anomalies` in `Quality_report` during replay, but are still applied in stream order without reordering.
- **Session Cutoff:** The LOBSTER preprocessor filters out messages at or after `57600_000_000_000` ns (16:00:00 exchange time).

## 3. Preconditions, Duplicates & Guarded vs. Unguarded Execution
The kernel models eight event variants (`Submit`, `Cancel`, `Delete`, `ExecuteVisible`, `ExecuteHidden`, `CrossTrade`, `TradingHalt`, `Unknown`):
- **Passive Events:** `ExecuteHidden`, `CrossTrade`, `TradingHalt`, and `Unknown` leave the book state unchanged and emit a zero queue-position delta.
- **Precondition (`ValidMessage`, `MarketBook.v:599`):** Requires `0 <= size` for active messages. Note that zero-size submissions are permitted by the formal precondition unless filtered upstream. For `Submit`, `ValidMessage` requires a fresh order ID (`OrderMap.find id orders = None`). For reductions (`Cancel`, `Delete`, `ExecuteVisible`), `ValidMessage` requires the resolved target order to exist on the stated side of the book.
- **Duplicate Order IDs:**
  - *Guarded mode (`tree_safe_process_message`, default in `replay_runner.ml`):* Any `Submit` whose `id` is already resting in `orders` fails `tree_check_valid_message` and is rejected as a state-preserving no-op.
  - *Unguarded mode (`tree_process_message`):* Overwrites the entry in `orders` while appending a duplicate ID node to the level queue, violating `ValidBook` (`NoDup_OIDs`).

## 4. Opening Snapshots, Synthetic IDs & Unknown-ID Reductions
- **Opening Snapshot Seeding:** When an opening LOBSTER orderbook CSV is supplied, `preprocess_lobster_csv` aggregates resting volume per price level on line 1 and emits initial resting orders (`Tvms.read_initial_orders`, applied via `tree_process_initial_order`) with synthetic order ID `10^12 + price` (`1_000_000_000_000 + price`).
  - *Disjointness Assumptions:* Both bids and asks use the same `10^12 + price` formula. Absence of ID collisions between sides relies on the assumption that the opening snapshot is uncrossed (`best_bid < best_ask`, so no price level rests on both sides simultaneously). Absence of collisions with live feed messages relies on empirical LOBSTER order IDs remaining strictly below `10^12`.
- **Intraday Snapshots:** Intraday LOBSTER orderbook rows are **not** authoritative state replacements. When `-verify <orderbook.csv>` is passed, intraday rows are used strictly for non-destructive top-$N$ parity auditing; destructive snapshot resynchronisation is not implemented in the verified kernel.
- **Unknown-ID Reductions & Dead `-price` Fallback (`MarketBook.v:73-124`):** When a reduction (`Cancel`, `Delete`, `ExecuteVisible`) arrives for an order ID absent from `orders` (such as a pre-session order hidden inside the opening aggregate snapshot under its real venue ID):
  1. `get_target_order_details` checks for a fallback order with `anon_id = -price`. Because the LOBSTER preprocessor seeds snapshot orders with `10^12 + price` rather than `-price`, **this `-price` fallback never fires on LOBSTER-preprocessed feeds** (it is retained in `MarketBook.v` only to preserve line-for-line proof compatibility with the frozen paper artifact, and is a candidate for removal or unification in a future revision).
  2. Consequently, `get_target_order_details` returns `None`. In **guarded mode** (`tree_safe_process_message`), `ValidActiveMessage` evaluates to `False` and the unmatched reduction is **rejected** (counted under `unmatched_cancels`). In **unguarded mode** (`tree_process_message`), execution enters the **unverified aggregate-volume branch** (`MarketBook.v:100-124`), decrementing `level.total_volume` without updating the per-order queue—a path excluded from `ValidMessage` invariant preservation because it breaks `ValidLevel` whenever queued orders remain at that price.

## 5. Modifications, Corrections & Determinism Guarantees
- **Order Modifications & Trade Corrections:** Explicit `Replace`/`Modify` messages and retroactive trade busts/corrections are not primitive constructors of the 8-event kernel. Venue modifications must be decomposed upstream into cancellations and submissions; retroactive trade busts are unmodelled.
- **Determinism & Equivalence:** Single-core replay (`main.exe`) is strictly deterministic, producing bit-identical final books, queue-position deltas, and `Replay_manifest` SHA-256 records across runs. By `tree_run_from_empty_refines`, the extracted AVL-tree engine produces top-$N$ depth snapshots and queue-position deltas identical to the abstract list specification (`book_equiv`) on all `ValidTrace` prefixes. In the asynchronous multicore shell (`decoupled_multicore_runner.exe`), OS thread scheduling makes the exact tick at which a slow-loop `Atomic.t` parameter snapshot is sampled non-deterministic across runs, though every individual kernel transition remains pure.
