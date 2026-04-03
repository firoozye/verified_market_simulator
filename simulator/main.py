import socket
import os
from structs import Snapshot
from typing import Optional
from threading import Condition, Thread
from copy import copy
from time import sleep

# Path to the socket file
server_address = './data_pipe.sock'

snapshot: Optional[Snapshot]  = None

condition = Condition()

def clean_up_before_starting():
    if os.path.exists(server_address):
        os.remove(server_address)

def start_server():
    global snapshot

    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(server_address)
    server.listen(1)
    print(f"Server is listening on {server_address}...")
    connection, _ = server.accept()
    try:
        while True:
            data = connection.recv(1024)
            if data:
                d = data.decode()
                with condition:
                    snapshot = Snapshot.from_str(d)
                    print(snapshot, "main thread")
                    condition.notify()
    finally:
        connection.close()

def algorithm():
    with condition:
        condition.wait()
    assert snapshot is not None

    while True:
        with condition:
            local_clone: Snapshot = copy(snapshot)
        # Processing goes here
        sleep(2.5)
        print(local_clone, "algo")
        with condition:
            condition.wait()


if __name__ == "__main__":
    clean_up_before_starting()
    Thread(target=start_server).start()
    Thread(target=algorithm).start()
