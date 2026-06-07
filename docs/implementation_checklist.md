# Architecture Implementation Checklist

This checklist tracks our progress against the design established in `proposed_architecture.typ`. 
Use this document to ensure all system components meet their functional contracts before we call the simulator "complete".

## 1. Core Data Models (`simulator/models.py`)
- [ ] **Remove Old Feedback Mechanisms**: Remove `AlgorithmFeedback` and `PortfolioState` from `MarketState` now that feedback is event-driven.
- [x] **Basic Primitives**: Define `Order`, `AlgoOrder`, `OrderState`, `Snapshot`, and `MessageDirection`.
- [x] **Algorithm Events**: Define `AlgorithmEvent` and `TimedAlgorithmEvent`.

## 2. Clock (`simulator/clock.py`)
- [ ] **Clock Interface**: Implement `now()` returning the current simulation time.
- [ ] **Advance Mechanism**: Implement `advance(delta)` to move time forward deterministically.
- [ ] **Strict Monotonicity**: Ensure time can only move forward.

## 3. Streamer (`simulator/streamer.py`)
- [ ] **Data Ingestion**: Ability to read snapshots from CSV/binary/LOBSTER data (e.g. into `Snapshot` models).
- [ ] **Next Available Snapshot**: Implement `next_available(now)` to serve the next snapshot without blocking.
- [ ] **Time-dependence**: Ensure snapshots are only served when the simulation clock reaches their timestamp.

## 4. Market / End-to-End Simulator (`simulator/market.py`)
- [ ] **Is Running**: Implement `is_running()` to check if the simulation has finished (all data exhausted).
- [ ] **Market State Management**: Implement `process_snapshot(now, snapshot)` to maintain the visible order book.
- [ ] **Getter**: Implement `get_market_state()` returning a clean `MarketState` (no embedded feedback).
- [ ] **Event Processing**: Implement `process_due_algorithm_events(now) -> tuple[list[AlgoOrder], list[AlgoOrder]]`.
    - [ ] Calculate fills against the current snapshot (crossing).
    - [ ] Manage partial fills and state transitions.
- [ ] **Delay Rules**: Implement `apply_delay_rules(now, events) -> list[TimedAlgorithmEvent]` to simulate latency.
- [ ] **Event Scheduling**: Implement `schedule_algorithm_event(events)` to enqueue delayed events.

## 5. Algorithm (`simulator/algorithm.py`)
- [x] **Base Abstract Class**: `Algorithm` defined with an interface.
- [x] **Tick Processor**: `process(now, visible_market_state)` exists and returns `list[AlgorithmEvent]`.
- [x] **Feedback Hooks**: `on_order_filled` and `on_order_canceled` interfaces added in the architecture (needs to be checked in actual base class if not fully implemented).
- [x] **Sample Algorithm**: `MeanReversionAlgorithm` implemented and functioning based on mid-price.

## 6. The Event Loop (`simulator/main.py`)
- [ ] **Strict Tick Loop**: Implement the `while simulator.is_running():` loop defined in the architecture.
- [ ] **Hook Integration**: Wire up `just_executed_orders` and `canceled_orders` to call `algorithm.on_order_filled/canceled`.
- [ ] **Tick Advancement**: Safely tick the clock forward by `tick_size()` continuously.

## 7. Engine Mechanics (`simulator/algoMarketOrders.py`)
- [ ] **Order Sorting/Priority**: Helper methods to enforce price-time priority on algorithm orders.
- [ ] **Combine/Cross**: Logic to merge algorithm orders with the main snapshot (`combine_with_snapshot`, `cross_with_market_snapshot`).

## 8. Verification & Testing
- [ ] **Determinism Test**: Run the same algorithm/dataset twice, ensure exact same output.
- [ ] **Latency Test**: Ensure an order scheduled at T+10ms does not execute against a snapshot at T+5ms.
- [ ] **Performance Profile**: Ensure garbage collection doesn't stall the event loop on huge datasets.