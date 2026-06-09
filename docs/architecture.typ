= Architecture

#outline()

== Main Loop

It would look something like this:
```python
while market.is_running():
    snapshot = streamer.next_available(now)
    if snapshot is None:
            clock.advance(market.tick_size())
            continue
    market.process_snapshot(clock.now(), snapshot)
    filled_orders = market.process_due_algorithm_events(clock.now())
    visible_market_state = market.get_market_state(DEPTH)
    algo_event = algorithm.process(clock.now(), visible_market_state, filled_orders)
    market.schedule_algorithm_event(algo_event, clock.now())
    clock.advance(market.tick_size())
```

== Clock
The clock is a simple class that keeps track of the current time and can be advanced by a given amount. It can also provide the current time to the market and algorithm.

=== Responsibilities
- Define the current simulation time
- Advance time detrministically when asked

=== Contract
- Monotonocity: Time should only move forward when advanced.
- Determinism: Given the same sequence of advances, the clock should always return the same current time.

=== Interface
```python
def now(self) -> datetime:
    # Returns the current simulation time
def advance(self, delta: timedelta) -> None:
    # Advances the current time by the given delta
```

== Streamer
The streamer sends binary/string data of snapshots to the market.

=== Responsibilities
- Maintain whatever internal state it needs
- Ingest the data how it wants
- When asked, provide the market with the current snapshot if it has one for the given time.
- Be deterministic in snapshot order given the same time and data.


=== Contract
- Monotonocity: Snapshots are returned in non-decreasing order of time.
- Time-dependence: The streamer should be initialised with some timing policy so that it knows when to provide snapshots to the market. This is important for ensuring that the simulator can run a deterministic event loop based on time.

=== Interface
```python
def next_available(self, now: ClockTime) -> Snapshot | None:
    # Return the next available snapshot for the given time, or None if no snapshot is available.
```

== Market
The market is the main component that runs the event loop and processes snapshots and algorithms.

=== Responsibilities
- Run the main event loop based on the clock.
- When given a snapshot, update its internal state accordingly.
- When asked, provide the algorithm with the current state of the market.
- Be deterministic in its state updates and outputs given the same sequence of snapshots.
- Accept algorithm events and update the market state accordingly.
- Apply delay rules to events if necessary.

=== Contract
- Auditability: The market should be able to log all state changes and events for later verification.
- Determinism: Given the same sequence of snapshots and algorithm events, the market should always produce the same market state and outputs.
- Algorithm Interaction: The simulator should correctly process algorithm events and update the market state accordingly.

=== Interface
```python

def is_running(self) -> bool:
    # Return whether the simulator is still running or has completed processing all snapshots.
def process_snapshot(self, now: datetime, snapshot: Snapshot) -> None:
    # Process the given snapshot and update the market state accordingly.
def get_market_state(self, depth: int) -> VisibleMarketState:
    # Return the current state of the market for the algorithm to use.
def schedule_algorithm_event(self, event: list[PartialMessage], now: datetime) -> None:
    # Schedule the given algorithm event to be processed by the simulator.

def process_due_algorithm_events(self, now: ClockTime) -> None:
    # Process any algorithm events that are due at the current time and update the market state accordingly.

def tick_size(self) -> TimeDelta:
    # Return the time delta that represents one tick of the simulator's clock.
```


== Algorithm
The algorithm is the component that makes trading decisions based on the market state provided by the simulator.

=== Responsibilities
- Receive the current market state from the simulator.
- Make trading decisions based on the market state and its internal logic.


=== Contract
- Time-stamped Decisions: The algorithm's decisions should be stamped with the current simulation time.


=== Interface
```python
def process(self, now: datetime, visible_market_state: VisibleMarketState) -> list[PartialMessage]:
    # Make trading decisions based on the current market state provided by the simulator.
```


== Delay Rules
Delay rules are applied to algorithm events to simulate real-world latencies and processing times.

=== Algorithm Event Delay Rules
The idea here is to let the algorithm run synchronously at the current time stamp and then apply some delay rule to its event which we can decide deterministically.

So the algo makes a decision at time t_obs and then we apply some delay rule to it which gives us a new time t_event = t_obs + delay. We then schedule the event to be processed by the simulator at time t_event.


== Source Timing Policy
The timing in between snapshots isnt given as far as i know, so we have to initialise the streamer with some timing policy. This policy would be based on the time delta used by our clock.


== Ties for algorithm events and snapshots
If we have an algorithm event and a snapshot that are both scheduled for the same time, we need to decide on a deterministic order of processing. I propose we do snapshots first.
