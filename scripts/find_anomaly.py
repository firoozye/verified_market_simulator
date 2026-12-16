import csv
import sys
from collections import defaultdict, deque


def find_anomalies(message_file):
    order_book = defaultdict(deque)
    orders = {}
    skipped_orders = {}
    
    with open(message_file, 'r') as f:
        reader = csv.reader(f)
        for row in reader:
            time = row[0]
            event_type = int(row[1])
            order_id = int(row[2])
            size = int(row[3])
            price = int(row[4])
            direction = int(row[5])
            
            # If a previously skipped order is now experiencing a CANCEL event, we found a perfect anomaly!
            if order_id in skipped_orders and time != skipped_orders[order_id]['time_skipped'] and event_type in (2, 3):
                info = skipped_orders[order_id]
                print("==================================================")
                print(f"PERFECT CANCEL ANOMALY FOUND for Order ID {order_id}!")
                print(f"Order was skipped at time {info['time_skipped']} by Executed Order {info['skipped_by']}.")
                print(f"Now, at later time {time}, Order {order_id} is being CANCELLED (Event {event_type}, Size {size}).")
                print("This proves it was in the book, bypassed, and eventually cancelled, creating a desync.")
                print(f"Details of skipped order: Price {price}, Direction {direction}, Size was {orders[order_id]['size']}")
                print("==================================================")
                return
                
            if event_type == 1:
                order_book[(price, direction)].append([order_id, size, time])
                orders[order_id] = {'price': price, 'direction': direction, 'size': size, 'time': time}
                
            elif event_type in (2, 3):
                if order_id in orders:
                    book_q = order_book[(price, direction)]
                    for i in range(len(book_q)):
                        if book_q[i][0] == order_id:
                            if event_type == 3:
                                del book_q[i]
                            elif event_type == 2:
                                book_q[i][1] -= size
                                if book_q[i][1] <= 0:
                                    del book_q[i]
                            break
                    
                    if event_type == 3:
                        del orders[order_id]
                    else:
                        orders[order_id]['size'] -= size
                        if orders[order_id]['size'] <= 0:
                            del orders[order_id]
            
            elif event_type == 4:
                if order_id in orders:
                    book_q = order_book[(price, direction)]
                    idx = -1
                    for i in range(len(book_q)):
                        if book_q[i][0] == order_id:
                            idx = i
                            break
                    
                    if idx > 0:
                        for i in range(idx):
                            ahead_id = book_q[i][0]
                            if ahead_id not in skipped_orders:
                                skipped_orders[ahead_id] = {
                                    'skipped_by': order_id,
                                    'time_skipped': time,
                                    'price': price,
                                    'direction': direction
                                }
                        
                    if idx != -1:
                        book_q[idx][1] -= size
                        if book_q[idx][1] <= 0:
                            del book_q[idx]
                        
                        orders[order_id]['size'] -= size
                        if orders[order_id]['size'] <= 0:
                            del orders[order_id]

if __name__ == '__main__':
    msg_file = sys.argv[1]
    find_anomalies(msg_file)
