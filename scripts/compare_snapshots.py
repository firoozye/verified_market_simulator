import subprocess
import sys


def main():
    if len(sys.argv) not in (3, 4):
        print(
            "Usage: python compare_snapshots.py "
            "<message_file> <orderbook_file> [verification_message_file]"
        )
        sys.exit(1)

    message_file = sys.argv[1]
    orderbook_file = sys.argv[2]
    verif_message_file = sys.argv[3] if len(sys.argv) == 4 else message_file

    # Determine if we need an initial orderbook
    with open(message_file, "r") as f:
        first_time = float(next(f).split(",")[0])

    preprocessor_orderbook = orderbook_file
    if first_time < 34200.0:  # Before 9:30 AM
        print("Detected pre-market start time. Initializing with empty orderbook.")
        preprocessor_orderbook = "none"

    print(f"--- Running Preprocessor on {message_file} ---")
    try:
        subprocess.run(
            [
                "nix",
                "develop",
                "-c",
                "env",
                "PYTHONPATH=.",
                "python",
                "src/preprocessor/main.py",
                message_file,
                preprocessor_orderbook,
                "data/output_dense.bin",
            ],
            check=True,
        )
    except subprocess.CalledProcessError:
        print("Preprocessor failed to run.")
        sys.exit(1)

    print("--- Running OCaml Simulator ---")
    try:
        subprocess.run(
            [
                "nix",
                "develop",
                "-c",
                "dune",
                "exec",
                "simulator/bin/main.exe",
                "data/output_dense.bin",
            ],
            check=True,
        )
    except subprocess.CalledProcessError:
        print("OCaml simulator failed to run.")
        sys.exit(1)

    if orderbook_file.lower() == "none":
        print("No orderbook file provided. Skipping comparison.")
        sys.exit(0)

    print("--- Extracting Snapshots ---")
    # Read the final snapshot from OCaml
    try:
        with open("data/ocaml_test_book.csv", "r") as f:
            lines = f.readlines()
            ocaml_final = lines[-1].strip() if lines else ""
    except FileNotFoundError:
        print("data/ocaml_test_book.csv not found!")
        sys.exit(1)

    # Read the final snapshot from Lobster
    try:
        target_line = None
        # Use verification message file to find the line index
        # since orderbook has no timestamps
        with open(verif_message_file, "r") as f:
            for i, line in enumerate(f):
                time_s = float(line.split(",")[0])
                if time_s >= 57600.0:
                    target_line = i
                    break

        if target_line is None:
            target_line = sum(1 for line in open(verif_message_file))

        with open(orderbook_file, "r") as f:
            for i, line in enumerate(f):
                if i + 1 == target_line:
                    lobster_final = line.strip()
                    break
            else:
                print(f"Lobster file has fewer than {target_line} lines.")
                sys.exit(1)
    except FileNotFoundError:
        print(f"{orderbook_file} not found!")
        sys.exit(1)

    print("\n--- Comparison Results ---")
    print(f"OCaml Final:   {ocaml_final}")
    print(f"Lobster Final: {lobster_final}")

    if ocaml_final == lobster_final:
        print("\n✅ PERFECT MATCH! The pure functional engine maintained 100% parity.")
    else:
        print("\n❌ DRIFT DETECTED!")

        # Parse and show differences
        ocaml_parts = ocaml_final.split(",")
        lobster_parts = lobster_final.split(",")

        levels = 10
        print(f"\nDetailed Level Breakdown (Top {levels} Levels):")
        for i in range(levels):
            base_idx = i * 4
            if base_idx + 3 < len(ocaml_parts) and base_idx + 3 < len(lobster_parts):
                o_ap, o_av, o_bp, o_bv = ocaml_parts[base_idx : base_idx + 4]
                l_ap, l_av, l_bp, l_bv = lobster_parts[base_idx : base_idx + 4]

                print(f"Level {i + 1}:")
                if o_ap != l_ap or o_av != l_av:
                    print(
                        f"  ASK DIFF -> OCaml: {o_av} @ {o_ap} | "
                        f"Lobster: {l_av} @ {l_ap}"
                    )
                else:
                    print(f"  ASK OK   -> {o_av} @ {o_ap}")

                if o_bp != l_bp or o_bv != l_bv:
                    print(
                        f"  BID DIFF -> OCaml: {o_bv} @ {o_bp} | "
                        f"Lobster: {l_bv} @ {l_bp}"
                    )
                else:
                    print(f"  BID OK   -> {o_bv} @ {o_bp}")


if __name__ == "__main__":
    main()
