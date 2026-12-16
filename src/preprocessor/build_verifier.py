import csv
import struct
import sys
from pathlib import Path

from src.preprocessor.main import parse_time


def main():
    if len(sys.argv) != 4:
        print(
            "Usage: python -m src.preprocessor.build_verifier "
            "<message_10.csv> <orderbook_10.csv> <verification.bin>"
        )
        sys.exit(1)

    msg_file = Path(sys.argv[1])
    ob_file = Path(sys.argv[2])
    out_file = Path(sys.argv[3])

    print(f"Building verification file from {msg_file.name} and {ob_file.name}...")

    count = 0
    with (
        open(msg_file, "r") as mf,
        open(ob_file, "r") as of,
        open(out_file, "wb") as outf,
    ):
        m_reader = csv.reader(mf)
        o_reader = csv.reader(of)

        for m_row, o_row in zip(m_reader, o_reader):
            time_ns = parse_time(m_row[0])
            order_id = int(m_row[2])

            # Pack time_ns (q) and order_id (q)
            outf.write(struct.pack("<qq", time_ns, order_id))

            # orderbook_10.csv has 40 values for top 10 levels (ap, av, bp, bv) * 10
            # If the CSV happens to have more, we only take the first 40
            levels = [int(float(x)) for x in o_row[:40]]
            outf.write(struct.pack("<40q", *levels))

            count += 1
            if count % 100000 == 0:
                print(f"Packed {count} verification checkpoints...")

    print(f"Successfully packed {count} checkpoints to {out_file.name}!")


if __name__ == "__main__":
    main()
