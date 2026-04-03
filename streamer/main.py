import argparse
import socket
from time import sleep

"""
Client server architecture

Streamer is client
Simulator is server
"""

TIME_BETWEEN_MESSAGES = 1

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Stream a file path.")
    parser.add_argument("path", help="The path to the file or directory", type=str)
    args = parser.parse_args()
    target_path = args.path

    server_address = "./data_pipe.sock"

    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)

    try:
        # Connect to the server via the file path
        client.connect(server_address)
        with open(target_path, "r") as f:
            for line in f:
                sleep(TIME_BETWEEN_MESSAGES)
                client.sendall(line.encode("utf-8"))

                # response = client.recv(1024)
                # print(f"Server says: {response.decode()}")
    finally:
        client.close()


