#!/bin/bash

# 1. Define a cleanup function
cleanup() {
    echo "Shutting down programs..."
    # Kill the processes we saved in variables
    kill "$PID1" "$PID2" 2>/dev/null
    exit
}

# 2. Set the trap
# This tells the script: "If you exit (EXIT) or get interrupted (SIGINT), run cleanup"
trap cleanup EXIT SIGINT SIGTERM

# 3. Start your programs in the background
python3 simulator/main.py & 
PID1=$! # $! captures the PID of the last backgrounded process

sleep 1

python3 streamer/main.py data/AIZ_2016-03-01_34140000_57660000_orderbook_10.csv &
PID2=$!

echo "Programs started (PIDs: $PID1, $PID2). Press Ctrl+C to stop everything."

# 4. Wait for the programs
# Without 'wait', the script would finish immediately and trigger the trap
wait