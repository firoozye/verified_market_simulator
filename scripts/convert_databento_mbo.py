#!/usr/bin/env python3
"""Convert a Databento MBO (order-by-order) DBN file to the TVMS format the engine reads.

    python3 scripts/convert_databento_mbo.py data/ES/ES.c.0_2025-03-03.mbo.dbn.zst [more .mbo.dbn.zst files]

Each input is written next to itself as .mbo.tvms. One instrument per file.

The engine has four book-changing events: Submit, Cancel (partial reduction in place),
Delete (full removal) and ExecuteVisible (reduction caused by a trade). Databento MBO
actions are mapped onto them by their effect on the book:

  A  Add      -> Submit. Adds carrying the snapshot flag form the initial book.
  C  Cancel   -> Delete when it removes the whole resting size, else Cancel.
  M  Modify   -> same price, smaller size: Cancel for the difference (keeps queue priority);
                 same price, same size: nothing;
                 price change or size increase: Delete then Submit with the same id
                 (loses queue priority, as on CME Globex and Nasdaq).
  R  Clear    -> Delete of every resting order.
  T  Trade, F Fill, N None -> no book change. A fill is remembered so that the Cancel or
                 Modify that follows it for the same order is emitted as ExecuteVisible.

Records that refer to an order the converter has never seen are skipped and counted.
"""
import collections
import struct
import sys

import numpy as np

try:
    import databento as db
except ImportError:
    sys.exit("Error: 'databento' SDK is not installed. Please run: pip install databento")

SUBMIT, CANCEL, DELETE, EXECUTE_VISIBLE = 1, 2, 3, 4
F_SNAPSHOT = 32
UNDEF_PRICE = np.iinfo(np.int64).max
# Databento prices are fixed-point with 9 decimals; TVMS uses 4.
PRICE_DIVISOR = 100_000
NS_PER_DAY = 86_400 * 1_000_000_000


def convert(input_path, output_path):
    arr = db.DBNStore.from_file(input_path).to_ndarray()
    action = arr["action"].astype("S1")
    side = arr["side"].astype("S1")
    order_id, price, size = arr["order_id"], arr["price"], arr["size"]
    flags, ts_event = arr["flags"], arr["ts_event"]

    instruments = np.unique(arr["instrument_id"])
    if len(instruments) > 1:
        sys.exit(f"{input_path}: {len(instruments)} instruments in one file. The engine holds one book, "
                 "so convert one instrument per file (request a single contract or a continuous symbol).")

    n = len(arr)
    first_live = int(np.argmax((flags & F_SNAPSHOT) == 0)) if n else 0
    if n and (flags[0] & F_SNAPSHOT) and not ((flags & F_SNAPSHOT) == 0).any():
        first_live = n
    midnight_epoch = int(ts_event[first_live] // NS_PER_DAY * NS_PER_DAY) if first_live < n else 0

    book = {}            # order id -> [tvms side, tvms price, size]
    pending_fill = set() # orders filled since their last book change
    stats = collections.Counter()
    initial = {1: [], -1: []}
    messages = bytearray()
    pack = struct.Struct("=Bbqqqq").pack

    def emit(event, o, sz, i):
        b = book[o]
        messages.extend(pack(event, b[0], int(ts_event[i]) - midnight_epoch, o, sz, b[1]))
        stats[("emitted", event)] += 1

    def freeze_snapshot():
        return {s: [(o, book[o][2], book[o][1]) for o in initial[s]] for s in (-1, 1)}

    snapshot_state = None
    for i in range(n):
        if i == first_live:
            snapshot_state = freeze_snapshot()
        a = action[i]
        o = int(order_id[i])
        snapshot = i < first_live

        if a == b"A":
            if price[i] == UNDEF_PRICE or side[i] == b"N":
                stats["add_without_price_or_side"] += 1
                continue
            if o in book:
                stats["add_of_existing_id"] += 1
                continue
            s = 1 if side[i] == b"B" else -1
            book[o] = [s, int(price[i]) // PRICE_DIVISOR, int(size[i])]
            pending_fill.discard(o)
            if snapshot:
                initial[s].append(o)
            else:
                emit(SUBMIT, o, int(size[i]), i)

        elif a == b"C":
            b = book.get(o)
            if b is None:
                stats["cancel_of_unknown_id"] += 1
                continue
            executed = o in pending_fill
            pending_fill.discard(o)
            removed = int(size[i])
            if removed >= b[2]:
                emit(EXECUTE_VISIBLE if executed else DELETE, o, b[2], i)
                del book[o]
            else:
                emit(EXECUTE_VISIBLE if executed else CANCEL, o, removed, i)
                b[2] -= removed

        elif a == b"M":
            b = book.get(o)
            if b is None:
                stats["modify_of_unknown_id"] += 1
                continue
            executed = o in pending_fill
            pending_fill.discard(o)
            new_price, new_size = int(price[i]) // PRICE_DIVISOR, int(size[i])
            if new_price == b[1] and new_size == b[2]:
                stats["modify_without_change"] += 1
            elif new_price == b[1] and new_size < b[2]:
                emit(EXECUTE_VISIBLE if executed else CANCEL, o, b[2] - new_size, i)
                b[2] = new_size
                stats["modify_keeping_priority"] += 1
            else:
                emit(DELETE, o, b[2], i)
                b[1], b[2] = new_price, new_size
                emit(SUBMIT, o, new_size, i)
                stats["modify_losing_priority"] += 1

        elif a == b"F":
            if o in book:
                pending_fill.add(o)
            else:
                stats["fill_of_unknown_id"] += 1

        elif a == b"R":
            if snapshot:
                book.clear()
                initial = {1: [], -1: []}
            else:
                for o2 in list(book):
                    emit(DELETE, o2, book[o2][2], i)
                book.clear()
            pending_fill.clear()
            stats["clear"] += 1

        else:  # T, N
            stats["no_book_effect"] += 1

    if snapshot_state is None:
        snapshot_state = freeze_snapshot()

    # The initial book is the snapshot as it stood when the first live record arrived.
    with open(output_path, "wb") as f:
        f.write(b"TVMS")
        f.write(struct.pack("=Bq", 1, midnight_epoch))
        for s in (-1, 1):  # asks, then bids
            orders = snapshot_state[s]
            f.write(struct.pack("=i", len(orders)))
            for (o, sz, px) in orders:
                f.write(struct.pack("=qqq", o, sz, px))
        f.write(messages)

    return stats, len(messages) // 34, len(book)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    names = {SUBMIT: "Submit", CANCEL: "Cancel", DELETE: "Delete", EXECUTE_VISIBLE: "ExecuteVisible"}
    # Each input file is converted on its own: a Databento day starts with its own book
    # snapshot, so days do not depend on each other.
    for input_path in sys.argv[1:]:
        output_path = input_path.replace(".mbo.dbn.zst", ".mbo.tvms")
        if output_path == input_path:
            output_path = input_path + ".tvms"
        stats, n_messages, n_resting = convert(input_path, output_path)
        print(f"Wrote {output_path}: {n_messages} messages, {n_resting} orders resting at the end.")
        for key in sorted(stats, key=str):
            label = f"emitted {names[key[1]]}" if isinstance(key, tuple) else key
            print(f"  {label}: {stats[key]}")


if __name__ == "__main__":
    main()
