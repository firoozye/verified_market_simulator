import sys


def main():
    """
    Dummy strategy that listens to the OCaml simulator over stdio.
    It receives the market state JSON on stdin, and outputs an empty JSON array `[]`
    to stdout, indicating it takes no actions.
    """
    for line in sys.stdin:
        if not line.strip():
            continue

        # We can optionally parse the state here
        # state = json.loads(line)

        # Always output an empty list of actions and flush to avoid deadlocks
        print("[]", flush=True)


if __name__ == "__main__":
    main()
