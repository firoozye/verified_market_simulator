import socket
import os

# Path to the socket file
server_address = './data_pipe.sock'

def clean_up_before_starting():
    if os.path.exists(server_address):
        os.remove(server_address)

def start_server():
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(server_address)
    server.listen(1)
    print(f"Server is listening on {server_address}...")
    connection, client_address = server.accept()
    try:
        while True:
            data = connection.recv(1024)
            if data:
                print(f"Received: {data.decode()}")
                #connection.sendall(b"ACK")
    finally:
        connection.close()



if __name__ == "__main__":
    clean_up_before_starting()
    start_server()