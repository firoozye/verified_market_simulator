"""End-to-end main.exe tests for two-clock replay, audits, and projections."""

import argparse
import csv
import os
import re
import struct
import subprocess
import sys
import tempfile

DEFAULT_MAIN_EXE = (
    "/cs/research/fca/home0/firoozye/dev/verified_market_simulator/"
    "_build/default/simulator/bin/main.exe"
)


def _run_strategy(mode: str):
    stdin = sys.stdin.buffer
    stdout = sys.stdout.buffer

    def read_exact(n):
        buf = b""
        while len(buf) < n:
            chunk = stdin.read(n - len(buf))
            if not chunk:
                return None
            buf += chunk
        return buf

    step = 0
    log_path = os.environ.get("VMS_OBS_LOG")
    obs_log = open(log_path, "w") if log_path else None

    while True:
        state = read_exact(82)
        if state is None:
            break
        (
            et,
            _side,
            t_obs,
            oid,
            sz,
            px,
            bb,
            _bbv,
            ba,
            _bav,
            pos,
            _pnl,
        ) = struct.unpack("<Bbqqqqqqqqqq", state)
        if obs_log:
            obs_log.write(f"{step},{et},{t_obs},{oid},{px},{bb},{ba},{pos},{sz}\n")
        nf_raw = read_exact(4)
        if nf_raw is None:
            break
        (nf,) = struct.unpack("<i", nf_raw)
        if nf > 0:
            read_exact(25 * nf)

        actions = []
        if mode == "paired_cancel":
            if step == 0:
                actions.append((1, 1, 9001, 10000, 100))
            elif step == 1:
                actions.append((2, 1, 9001, 10000, 100))
        elif mode == "zero_delay_after_delete":
            if step == 1:
                actions.append((1, 1, 9002, 10000, 100))
        elif mode == "dup_and_partial_eof":
            if step == 0:
                actions.append((1, 1, 9003, 10000, 100))
            elif step == 2:
                actions.append((2, 1, 9003, 10000, 80))
            elif step == 3:
                actions.append((2, 1, 9003, 10000, 60))
        elif mode == "eof_conflated_fill":
            if step == 0:
                actions.append((1, 1, 9004, 10000, 100))
        elif mode == "reuse_fresh":
            if step == 0:
                actions.append((1, 1, 9001, 9900, 50))
            elif step == 1:
                actions.append((2, 1, 9001, 9900, 50))
            elif step == 2:
                actions.append((1, 1, 9002, 10100, 50))
            elif step == 3:
                actions.append((2, 1, 9002, 10100, 50))
        elif mode == "reuse_blocked":
            if step == 0:
                actions.append((1, 1, 9001, 9900, 50))
            elif step == 1:
                actions.append((2, 1, 9001, 9900, 50))
            elif step == 2:
                actions.append((1, 1, 9001, 10100, 50))
            elif step == 3:
                actions.append((2, 1, 9001, 10100, 50))

        stdout.write(struct.pack("<i", len(actions)))
        for a_et, a_side, a_oid, a_px, a_sz in actions:
            stdout.write(struct.pack("<Bbqqq", a_et, a_side, a_oid, a_px, a_sz))
        stdout.flush()
        step += 1

    if obs_log:
        obs_log.close()
    sys.exit(0)


def write_tvms(path: str, msgs):
    hdr = b"TVMS" + struct.pack("<BqII", 1, 0, 0, 0)
    body = b"".join(struct.pack("<Bbqqqq", *m) for m in msgs)
    with open(path, "wb") as f:
        f.write(hdr + body)


def run_main(
    main_exe: str,
    bin_path: str,
    mode: str,
    extra_args: list[str],
    audit_path: str,
    obs_log: str | None = None,
):
    if os.path.exists(audit_path):
        os.remove(audit_path)
    strat_cmd = f"{sys.executable} {os.path.abspath(__file__)} --strategy {mode}"
    env = dict(os.environ)
    if obs_log:
        env["VMS_OBS_LOG"] = obs_log
    elif "VMS_OBS_LOG" in env:
        del env["VMS_OBS_LOG"]

    cmd = [
        main_exe,
        bin_path,
        "-audit-log",
        audit_path,
        "-strategy",
        strat_cmd,
    ] + extra_args
    res = subprocess.run(cmd, capture_output=True, text=True, check=True, env=env)
    m = re.search(r"Final Position:\s*(-?\d+)\s+shares", res.stdout)
    assert m, f"Missing Final Position:\n{res.stdout}"
    with open(audit_path, "r", newline="") as f:
        rows = list(csv.reader(f))
    return int(m.group(1)), rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--main-exe", default=DEFAULT_MAIN_EXE)
    ap.add_argument("--strategy", default=None)
    args = ap.parse_args()
    if args.strategy is not None:
        _run_strategy(args.strategy)

    main_exe = args.main_exe
    with tempfile.TemporaryDirectory() as tmp:
        # 1. Paired fast vs slow cancel
        b1 = os.path.join(tmp, "paired.bin")
        write_tvms(
            b1,
            [
                (1, 1, 900_000, 101, 100, 10000),
                (1, 1, 1_100_000, 104, 10, 9900),
                (1, 1, 1_950_000, 102, 100, 10000),
                (4, 1, 1_980_000, 101, 100, 10000),
                (4, 1, 2_000_000, 102, 100, 10000),
                (1, -1, 3_000_000, 103, 50, 10100),
            ],
        )
        pos_fast, rows_fast = run_main(
            main_exe,
            b1,
            "paired_cancel",
            [
                "-feed-view",
                "l3",
                "-wakeup-us",
                "0",
                "-feed-latency-us",
                "0",
                "-latency-us",
                "100",
            ],
            os.path.join(tmp, "a_fast.csv"),
        )
        assert pos_fast == 0 and len(rows_fast) == 1, (pos_fast, rows_fast)

        pos_slow, rows_slow = run_main(
            main_exe,
            b1,
            "paired_cancel",
            [
                "-feed-view",
                "l3",
                "-wakeup-us",
                "0",
                "-feed-latency-us",
                "0",
                "-latency-us",
                "1000",
            ],
            os.path.join(tmp, "a_slow.csv"),
        )
        assert pos_slow == 100 and len(rows_slow) == 2, (pos_slow, rows_slow)
        assert len(rows_slow[1]) == 6, f"CSV quoting broken: {rows_slow[1]}"
        assert rows_slow[1][1] == "1100000" and rows_slow[1][3] == "2100000"
        assert rows_slow[1][5] == "TooLateToCancel(oid=9001,filled=100)", rows_slow[1]

        # 2. Zero-delay buy after ask deletion must NOT fill against deleted ask
        b2 = os.path.join(tmp, "del_ask.bin")
        write_tvms(
            b2,
            [
                (1, -1, 500_000, 201, 100, 10000),
                (3, -1, 1_000_000, 201, 100, 10000),
                (1, 1, 2_000_000, 202, 10, 9900),
            ],
        )
        pos_del, _ = run_main(
            main_exe,
            b2,
            "zero_delay_after_delete",
            [
                "-feed-view",
                "l3",
                "-wakeup-us",
                "0",
                "-feed-latency-us",
                "0",
                "-latency-us",
                "0",
            ],
            os.path.join(tmp, "a_del.csv"),
        )
        assert pos_del == 0, f"Zero-delay buy filled against deleted ask! {pos_del}"

        # 3. PartialCancelTrimmed at EOF + duplicate cancel classification
        b3 = os.path.join(tmp, "partial_dup.bin")
        write_tvms(
            b3,
            [
                (1, 1, 100_000, 301, 40, 10000),
                (4, 1, 300_000, 301, 40, 10000),
                (1, 1, 2_200_000, 302, 40, 10000),
                (4, 1, 2_300_000, 302, 40, 10000),
            ],
        )
        pos_pd, rows_pd = run_main(
            main_exe,
            b3,
            "dup_and_partial_eof",
            [
                "-feed-view",
                "l3",
                "-wakeup-us",
                "0",
                "-feed-latency-us",
                "0",
                "-latency-us",
                "2000",
            ],
            os.path.join(tmp, "a_pd.csv"),
        )
        assert pos_pd == 40, f"Expected 40 partial fill, got {pos_pd}"
        assert len(rows_pd) == 3, rows_pd
        assert all(len(r) == 6 for r in rows_pd), rows_pd
        assert "PartialCancelTrimmed(oid=9003,req=80,rem=60)" in rows_pd[1][5]
        assert "AlreadyCancelledOrInactive(oid=9003)" in rows_pd[2][5]

        # 4. Top-N (topn:1 vs topn:2) and Conflated (conflated:1)
        b4 = os.path.join(tmp, "multilevel.bin")
        write_tvms(
            b4,
            [
                (1, 1, 100_000, 401, 50, 10000),
                (1, -1, 200_000, 402, 50, 10200),
                (1, 1, 300_000, 403, 50, 9900),
                (1, 1, 1_500_000, 404, 50, 10000),
            ],
        )
        obs_t1 = os.path.join(tmp, "obs_t1.log")
        obs_t2 = os.path.join(tmp, "obs_t2.log")
        obs_cf = os.path.join(tmp, "obs_cf.log")
        run_main(
            main_exe,
            b4,
            "noop",
            ["-feed-view", "topn:1", "-wakeup-us", "0"],
            os.path.join(tmp, "a_t1.csv"),
            obs_t1,
        )
        run_main(
            main_exe,
            b4,
            "noop",
            ["-feed-view", "topn:2", "-wakeup-us", "0"],
            os.path.join(tmp, "a_t2.csv"),
            obs_t2,
        )
        run_main(
            main_exe,
            b4,
            "noop",
            ["-feed-view", "conflated:1"],
            os.path.join(tmp, "a_cf.csv"),
            obs_cf,
        )

        n_t1 = sum(1 for _ in open(obs_t1))
        n_t2 = sum(1 for _ in open(obs_t2))
        cf_lines = [line.strip().split(",") for line in open(obs_cf) if line.strip()]
        assert n_t1 == 3 and n_t2 == 4, (n_t1, n_t2)
        assert [int(r[2]) for r in cf_lines] == [1_100_000, 2_100_000], cf_lines

        # 5. EOF conflation bucket includes fills due by bucket close,
        #    and identical closing books yield identical conflated frames
        b5a = os.path.join(tmp, "cf_eof_a.bin")
        b5b = os.path.join(tmp, "cf_eof_b.bin")
        write_tvms(
            b5a,
            [
                (1, -1, 100_000, 501, 100, 10000),
                (1, 1, 1_200_000, 502, 50, 9900),
            ],
        )
        write_tvms(
            b5b,
            [
                (1, -1, 100_000, 501, 100, 10000),
                (1, 1, 1_200_000, 502, 50, 9900),
                (1, 1, 1_300_000, 503, 25, 9800),
                (3, 1, 1_400_000, 503, 25, 9800),
            ],
        )
        obs_cfa = os.path.join(tmp, "obs_cfa.log")
        obs_cfb = os.path.join(tmp, "obs_cfb.log")
        pos_cfa, _ = run_main(
            main_exe,
            b5a,
            "eof_conflated_fill",
            ["-feed-view", "conflated:1", "-latency-us", "500"],
            os.path.join(tmp, "a_cfa.csv"),
            obs_cfa,
        )
        pos_cfb, _ = run_main(
            main_exe,
            b5b,
            "eof_conflated_fill",
            ["-feed-view", "conflated:1", "-latency-us", "500"],
            os.path.join(tmp, "a_cfb.csv"),
            obs_cfb,
        )
        assert pos_cfa == 100 and pos_cfb == 100
        rows_cfa = [line.strip().split(",") for line in open(obs_cfa) if line.strip()]
        rows_cfb = [line.strip().split(",") for line in open(obs_cfb) if line.strip()]
        assert rows_cfa == rows_cfb, (rows_cfa, rows_cfb)
        assert int(rows_cfa[-1][7]) == 100, f"EOF bucket missed fill: {rows_cfa}"

        # 6. Top-N (topn:2): deleting best ask exposes distinct level-2 prices
        b6a = os.path.join(tmp, "top2_a.bin")
        b6b = os.path.join(tmp, "top2_b.bin")
        write_tvms(
            b6a,
            [
                (1, -1, 100_000, 601, 50, 10100),
                (1, -1, 200_000, 602, 50, 10200),
                (1, -1, 300_000, 603, 50, 10400),
                (3, -1, 400_000, 601, 50, 10100),
            ],
        )
        write_tvms(
            b6b,
            [
                (1, -1, 100_000, 601, 50, 10100),
                (1, -1, 200_000, 602, 50, 10200),
                (1, -1, 300_000, 603, 50, 10300),
                (3, -1, 400_000, 601, 50, 10100),
            ],
        )
        obs_t2a = os.path.join(tmp, "obs_t2a.log")
        obs_t2b = os.path.join(tmp, "obs_t2b.log")
        run_main(
            main_exe,
            b6a,
            "noop",
            ["-feed-view", "topn:2", "-wakeup-us", "0"],
            os.path.join(tmp, "a_t2a.csv"),
            obs_t2a,
        )
        run_main(
            main_exe,
            b6b,
            "noop",
            ["-feed-view", "topn:2", "-wakeup-us", "0"],
            os.path.join(tmp, "a_t2b.csv"),
            obs_t2b,
        )
        t2a_lines = open(obs_t2a).read().splitlines()
        t2b_lines = open(obs_t2b).read().splitlines()
        assert t2a_lines[-1] != t2b_lines[-1], (t2a_lines[-1], t2b_lines[-1])

        # 7. Top-N (topn:2): visible level-2 add/cancel emits exact deltas only
        b7 = os.path.join(tmp, "top2_lvl2_deltas.bin")
        write_tvms(
            b7,
            [
                (1, -1, 100_000, 701, 50, 10100),
                (1, -1, 200_000, 702, 100, 10200),
                (1, 1, 250_000, 703, 50, 9900),
                (1, -1, 300_000, 704, 25, 10200),
                (2, -1, 400_000, 702, 10, 10200),
            ],
        )
        obs_t7 = os.path.join(tmp, "obs_t7.log")
        run_main(
            main_exe,
            b7,
            "noop",
            ["-feed-view", "topn:2", "-wakeup-us", "0"],
            os.path.join(tmp, "a_t7.csv"),
            obs_t7,
        )
        l2_vol = 0
        l2_history = []
        for line in open(obs_t7).read().splitlines():
            parts = [int(x) for x in line.split(",")]
            et, px, sz = parts[1], parts[4], parts[8]
            if px == 10200:
                if et == 1:
                    l2_vol += sz
                elif et in (2, 3, 4):
                    l2_vol -= sz
                l2_history.append(l2_vol)
        assert l2_history == [100, 125, 115], l2_history

        # 8. Session-unique order ID enforcement (Astra status 9):
        #    fresh ID 9002 fills 50 and logs TooLateToCancel; reused ID 9001 is rejected at Submit
        b8 = os.path.join(tmp, "reuse_check.bin")
        write_tvms(
            b8,
            [
                (1, -1, 1_000_000, 801, 200, 10100),
                (1, 1, 2_000_000, 802, 10, 9800),
                (1, 1, 3_000_000, 803, 10, 9800),
                (1, 1, 4_000_000, 804, 10, 9800),
                (1, 1, 5_000_000, 805, 10, 9800),
            ],
        )
        pos_fresh, rows_fresh = run_main(
            main_exe,
            b8,
            "reuse_fresh",
            ["-feed-view", "l3", "-wakeup-us", "0", "-feed-latency-us", "0", "-latency-us", "0"],
            os.path.join(tmp, "a_fresh.csv"),
        )
        assert pos_fresh == 50 and len(rows_fresh) == 2, (pos_fresh, rows_fresh)
        assert rows_fresh[1][5] == "TooLateToCancel(oid=9002,filled=50)", rows_fresh[1]

        pos_reused, rows_reused = run_main(
            main_exe,
            b8,
            "reuse_blocked",
            ["-feed-view", "l3", "-wakeup-us", "0", "-feed-latency-us", "0", "-latency-us", "0"],
            os.path.join(tmp, "a_reused.csv"),
        )
        assert pos_reused == 0 and len(rows_reused) == 3, (pos_reused, rows_reused)
        assert rows_reused[1][5] == "DuplicateOrderId(oid=9001)", rows_reused[1]
        assert rows_reused[2][5] == "AlreadyCancelledOrInactive(oid=9001)", rows_reused[2]

    print("TEST_REPLAY_LATENCY_E2E: ALL PASSED")


if __name__ == "__main__":
    main()
