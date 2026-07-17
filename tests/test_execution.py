from datetime import datetime

from src.market.execution_book import ExecutionBook
from src.models.models import (
    EventType,
    Message,
    MessageDirection,
    Order,
    OrderState,
    Snapshot,
)


def test_aggressive_ghost_fill():
    print("Running test_aggressive_ghost_fill...")
    # 1. Initialize Book with 100 shares at price 10000 on the ask
    snapshot = Snapshot(
        asks=(Order(size=100, price=10000),), bids=(Order(size=100, price=9000),)
    )
    eb = ExecutionBook().initialize_from_snapshot(snapshot)

    # 2. Algo submits aggressive BUY for 50 shares at 10000
    msg1 = Message(
        time=datetime.fromtimestamp(1),
        event_type=EventType.SUBMIT_ORDER,
        order_id=1,
        order=Order(size=50, price=10000),
        direction=MessageDirection.BUY,
    )
    eb, fills1 = eb.process_new_algo_message(msg1)

    assert len(fills1) == 1, f"Expected 1 fill, got {len(fills1)}"
    assert fills1[0].filled_size == 50, (
        f"Expected 50 filled, got {fills1[0].filled_size}"
    )
    assert fills1[0].order_state == OrderState.FILLED

    # 3. Algo submits another aggressive BUY for 100 shares at 10000
    msg2 = Message(
        time=datetime.fromtimestamp(2),
        event_type=EventType.SUBMIT_ORDER,
        order_id=2,
        order=Order(size=100, price=10000),
        direction=MessageDirection.BUY,
    )
    eb, fills2 = eb.process_new_algo_message(msg2)

    assert len(fills2) == 1, "Expected 1 partial fill"
    assert fills2[0].filled_size == 50, (
        f"Expected 50 filled (the remaining liquidity), got {fills2[0].filled_size}"
    )
    assert fills2[0].order_state == OrderState.PARTIALLY_FILLED

    # 4. Checking consumed liquidity dictionary
    # correctly tracked 100 total (50 from msg1 + 50 from msg2)
    # The default anon ID generated from Snapshot asks is -price = -10000
    consumed_volume = eb.consumed_order_volume.get(-10000, 0)
    assert consumed_volume == 100, (
        f"Expected consumed_order_volume to be 100, got {consumed_volume}"
    )
    print("test_aggressive_ghost_fill passed!\n")


def test_passive_queue_fill():
    print("Running test_passive_queue_fill...")
    # 1. Initialize Book with 100 shares at bid 9000
    snapshot = Snapshot(
        asks=(Order(size=100, price=10000),), bids=(Order(size=100, price=9000),)
    )
    eb = ExecutionBook().initialize_from_snapshot(snapshot)

    # 2. Algo submits passive BUY for 50 shares at 9000.
    #  It will queue behind the existing 100 shares.
    msg1 = Message(
        time=datetime.fromtimestamp(1),
        event_type=EventType.SUBMIT_ORDER,
        order_id=3,
        order=Order(size=50, price=9000),
        direction=MessageDirection.BUY,
    )
    eb, fills_algo = eb.process_new_algo_message(msg1)

    assert len(fills_algo) == 0, "Algo order should be passive and not get filled"

    # Verify queue position
    algo_bids = eb.algo_order_book.bids[9000]
    assert len(algo_bids) == 1
    assert algo_bids[0].queue_position == 100, (
        f"Expected queue pos 100, got {algo_bids[0].queue_position}"
    )

    # 3. Historical market executes 120 shares against the 9000 bid.
    # This will wipe out the top 100 shares (anon block) and
    # eat 20 shares into the algo's position.
    market_msg = Message(
        time=datetime.fromtimestamp(2),
        event_type=EventType.EXECUTE_VISIBLE,
        order_id=-9000,  # Anonymous block ID generated from initialize_from_snapshot
        order=Order(size=120, price=9000),
        direction=MessageDirection.BUY,
    )
    eb, fills_market = eb.process_new_market_message(market_msg)

    assert len(fills_market) == 1, "Expected algo to get passively filled"
    assert fills_market[0].filled_size == 20, (
        f"Expected 20 passive fill, got {fills_market[0].filled_size}"
    )
    assert fills_market[0].order_state == OrderState.PARTIALLY_FILLED

    # Remaining algo order should now be at the front of the queue (no volume ahead)
    remaining = eb.algo_order_book.bids[9000][0]
    assert remaining.queue_position >= 0
    assert remaining.queue_position == 0


def test_jit_hidden_execution():
    print("Running test_jit_hidden_execution...")
    # 1. Initialize Book with 100 shares at ask 10000
    snapshot = Snapshot(
        asks=(Order(size=100, price=10000),), bids=(Order(size=100, price=9000),)
    )
    eb = ExecutionBook().initialize_from_snapshot(snapshot)

    # 2. Algo submits passive SELL for 50 shares at 10000.
    # It will queue behind the existing 100 visible shares in the market book.
    msg1 = Message(
        time=datetime.fromtimestamp(1),
        event_type=EventType.SUBMIT_ORDER,
        order_id=4,
        order=Order(size=50, price=10000),
        direction=MessageDirection.SELL,
    )
    eb, fills_algo = eb.process_new_algo_message(msg1)

    assert len(fills_algo) == 0, "Algo order should be passive and not get filled"

    # Verify queue position
    algo_asks = eb.algo_order_book.asks[10000]
    assert len(algo_asks) == 1
    assert algo_asks[0].queue_position == 100, (
        f"Expected queue pos 100, got {algo_asks[0].queue_position}"
    )

    # 3. An EXECUTE_HIDDEN occurs for 120 shares at 10000.
    # Because it is an unknown ID, MarketOrderBook resolves its start_queue_position
    # to 100 (the total visible size of the market book at that price).
    # Since the algo is sitting at queue position 100, the 120 volume spills over
    # and fills the algo's entire 50 shares!
    market_msg = Message(
        time=datetime.fromtimestamp(2),
        event_type=EventType.EXECUTE_HIDDEN,
        order_id=9999,  # Unknown hidden ID
        order=Order(size=120, price=10000),
        direction=MessageDirection.SELL,
    )
    eb, fills_market = eb.process_new_market_message(market_msg)

    assert len(fills_market) == 1, (
        "Expected algo to steal the fill from the hidden execution!"
    )
    assert fills_market[0].filled_size == 50, (
        f"Expected 50 passive fill, got {fills_market[0].filled_size}"
    )
    assert fills_market[0].order_state == OrderState.FILLED
    print("test_jit_hidden_execution passed!\n")


if __name__ == "__main__":
    test_aggressive_ghost_fill()
    test_passive_queue_fill()
    test_jit_hidden_execution()
    print("All rigor tests passed mathematically!")
