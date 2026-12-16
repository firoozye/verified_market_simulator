#!/usr/bin/env python3
"""Convert a VMS dense binary day (.bin / .tvms, magic TVMS\\x01) into hftbacktest's
Level-3 market-by-order event format (.npz with one array named "data").

Usage: python export_hftbacktest.py <input.bin> <output.npz>

Only numpy (and optionally numba, for speed) is needed; the hftbacktest constants and
event dtype are reproduced below (hftbacktest/py-hftbacktest/hftbacktest/types.py).

Mapping of VMS/LOBSTER events (prices kept in VMS integer units, so use tick_size=1):
  1 Submit          -> ADD_ORDER(side, price, size, id)
  2 Cancel (partial)-> MODIFY_ORDER(id, price, remaining) or CANCEL_ORDER if nothing remains
  3 Delete          -> CANCEL_ORDER(id)
  4 Execute visible -> FILL(id, price, executed) then MODIFY_ORDER / CANCEL_ORDER as for 2
  5 Execute hidden  -> TRADE (no book change)
  6 Cross, 7 Halt   -> dropped
A reduction is full when its size is at least the resting size, as in VMS. hftbacktest
applies book changes only through ADD/MODIFY/CANCEL; FILL drives its queue model.
Reductions of unknown orders cannot be represented (hftbacktest rejects them) and are
dropped and counted; they are exactly the messages that fail VMS's ValidMessage.
"""
import sys

import numpy as np

DEPTH_EVENT, TRADE_EVENT = 1, 2
ADD_ORDER_EVENT, CANCEL_ORDER_EVENT, MODIFY_ORDER_EVENT, FILL_EVENT = 10, 11, 12, 13
EXCH_EVENT, LOCAL_EVENT, BUY_EVENT, SELL_EVENT = 1 << 31, 1 << 30, 1 << 29, 1 << 28

event_dtype = np.dtype(
    [("ev", "u8"), ("exch_ts", "i8"), ("local_ts", "i8"), ("px", "f8"), ("qty", "f8"),
     ("order_id", "u8"), ("ival", "i8"), ("fval", "f8")],
    align=True,
)
msg_dtype = np.dtype(
    [("event", "u1"), ("dir", "i1"), ("time", "<u8"), ("id", "<u8"), ("size", "<u8"), ("price", "<i8")]
)

try:
    from numba import njit
except ImportError:  # pure Python fallback, slower
    def njit(f):
        return f


def read_vms(path):
    raw = np.fromfile(path, dtype=np.uint8)
    if bytes(raw[:5]) != b"TVMS\x01":
        raise ValueError(f"{path}: not a VMS dense binary")
    epoch = int(np.frombuffer(raw[5:13].tobytes(), "<u8")[0])
    off = 13
    n_asks = int(np.frombuffer(raw[off:off + 4].tobytes(), "<u4")[0])
    off += 4 + 24 * n_asks
    n_bids = int(np.frombuffer(raw[off:off + 4].tobytes(), "<u4")[0])
    off += 4 + 24 * n_bids
    if n_asks or n_bids:
        raise ValueError("initial snapshot not supported; replay from an empty book")
    n = (len(raw) - off) // msg_dtype.itemsize
    msgs = np.frombuffer(raw[off:off + n * msg_dtype.itemsize].tobytes(), dtype=msg_dtype)
    return epoch, msgs


@njit
def _convert(ev_type, direction, time_ns, oid, size, price, base_ns, out_ev, out_ts, out_px, out_qty, out_id):
    resting = {}  # order id -> remaining size
    prices = {}   # order id -> price
    k = 0
    unknown = 0
    both = EXCH_EVENT | LOCAL_EVENT
    for i in range(ev_type.shape[0]):
        t = ev_type[i]
        side = BUY_EVENT if direction[i] == 1 else SELL_EVENT
        ts = base_ns + np.int64(time_ns[i])
        o = oid[i]
        if t == 1:
            resting[o] = size[i]
            prices[o] = price[i]
            out_ev[k] = ADD_ORDER_EVENT | both | side
            out_ts[k] = ts; out_px[k] = price[i]; out_qty[k] = size[i]; out_id[k] = o
            k += 1
        elif t == 2 or t == 3 or t == 4:
            if o not in resting:
                unknown += 1
                continue
            rem = resting[o]
            if t == 4:
                out_ev[k] = FILL_EVENT | both | side
                out_ts[k] = ts; out_px[k] = prices[o]; out_qty[k] = min(size[i], rem); out_id[k] = o
                k += 1
            if t == 3 or size[i] >= rem:
                out_ev[k] = CANCEL_ORDER_EVENT | both | side
                out_ts[k] = ts; out_px[k] = prices[o]; out_qty[k] = 0; out_id[k] = o
                del resting[o]
                del prices[o]
            else:
                rem -= size[i]
                resting[o] = rem
                out_ev[k] = MODIFY_ORDER_EVENT | both | side
                out_ts[k] = ts; out_px[k] = prices[o]; out_qty[k] = rem; out_id[k] = o
            k += 1
        elif t == 5:
            out_ev[k] = TRADE_EVENT | both | side
            out_ts[k] = ts; out_px[k] = price[i]; out_qty[k] = size[i]; out_id[k] = 0
            k += 1
    return k, unknown


def convert(path):
    epoch, m = read_vms(path)
    n = len(m)
    cap = 2 * n
    out_ev = np.zeros(cap, np.uint64)
    out_ts = np.zeros(cap, np.int64)
    out_px = np.zeros(cap, np.float64)
    out_qty = np.zeros(cap, np.float64)
    out_id = np.zeros(cap, np.uint64)
    k, unknown = _convert(m["event"].copy(), m["dir"].copy(), m["time"].copy(), m["id"].copy(),
                          m["size"].astype(np.int64), m["price"].copy(), np.int64(epoch) * 1_000_000_000,
                          out_ev, out_ts, out_px, out_qty, out_id)
    data = np.zeros(k, dtype=event_dtype)
    data["ev"] = out_ev[:k]
    data["exch_ts"] = out_ts[:k]
    data["local_ts"] = out_ts[:k]
    data["px"] = out_px[:k]
    data["qty"] = out_qty[:k]
    data["order_id"] = out_id[:k]
    return data, n, unknown


def main():
    data, n, unknown = convert(sys.argv[1])
    np.savez(sys.argv[2], data=data)
    print(f"messages={n} events={len(data)} unknown_target_reductions_dropped={unknown} -> {sys.argv[2]}")


if __name__ == "__main__":
    main()
