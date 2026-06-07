= Proposed Architecture
Currently, we have a data centered architecture where the simulator runs the  event loop based on when it received data from the streamer. To simplify verification, i believe we should run a tick/time based event loop where the simulator manages all time information.

It would look something like this:
```python 
while simulator.is_running():
    now = clock.now()
    maybe_snapshot = streamer.next_available(now)
    simulator.process_snapshot(now, maybe_snapshot)
    
    # Process due events and retrieve execution deltas
    just_executed_orders, canceled_orders = simulator.process_due_algorithm_events(now)
    
    # Synchronous feedback: let algorithm update its state before making new decisions
    for fill in just_executed_orders:
        algorithm.on_order_filled(now, fill)
    for cancel in canceled_orders:
        algorithm.on_order_canceled(now, cancel)
        
    visible_market_state = simulator.get_market_state()
    algoevents = algorithm.process(now, visible_market_state)
    
    timed_algoevents = simulator.apply_delay_rules(now, algoevents)
    simulator.schedule_algorithm_event(timed_algoevents)
    
    clock.advance(simulator.tick_size())
```

== Clock
The clock is a simple class that keeps track of the current time and can be advanced by a given amount. It can also provide the current time to the simulator and algorithm.

=== Responsibilities
- Define the current simulation time
- Advance time detrministically when asked

=== Contract
- Monotonocity: Time should only move forward when advanced.
- Determinism: Given the same sequence of advances, the clock should always return the same current time.

=== Interface
```python
def now(self) -> ClockTime:
    # Returns the current simulation time
def advance(self, delta: TimeDelta) -> None:
    # Advances the current time by the given delta
```


== Streamer
The streamer sends binary/string data of snapshots to the simulator.

=== Responsibilities
- Maintain whatever internal state it needs
- Ingest the data how it wants
- When asked, provide the simulator with the current snapshot if it has one for the given time.
- Be deterministic in snapshot order given the same time and data.


=== Contract
- Monotonocity: Snapshots are returned in non-decreasing order of time.
- Non-blocking: The streamer should preferably not blockwhen asked for a snapshot.
- Time-dependence: The streamer should be initialised with some timing policy so that it knows when to provide snapshots to the simulator. This is important for ensuring that the simulator can run a deterministic event loop based on time.

=== Interface
```python
def next_available(self, now: ClockTime) -> Optional[Snapshot]:
    # Return the next available snapshot for the given time, or None if no snapshot is available.
```

== Simulator
The simulator is the main component that runs the event loop and processes snapshots and algorithms.

=== Responsibilities
- Run the main event loop based on the clock.
- When given a snapshot, update its internal state accordingly.
- When asked, provide the algorithm with the current state of the market.
- Be deterministic in its state updates and outputs given the same sequence of snapshots.
- Accept algorithm events and update the market state accordingly.
- Apply delay rules to events if necessary.

=== Contract
- Auditability: The simulator should be able to log all state changes and events for later verification.
- Determinism: Given the same sequence of snapshots and algorithm events, the simulator should always produce the same market state and outputs.
- Algorithm Interaction: The simulator should correctly process algorithm events and update the market state accordingly.

=== Interface
```python

def is_running(self) -> bool:
    # Return whether the simulator is still running or has completed processing all snapshots.
def process_snapshot(self, now: ClockTime, snapshot: Optional[Snapshot]) -> None:
    # Process the given snapshot and update the market state accordingly.
def get_market_state(self) -> MarketState:
    # Return the current state of the market for the algorithm to use.
def schedule_algorithm_event(self, event: list[TimedAlgorithmEvent]) -> None:
    # Schedule the given algorithm event to be processed by the simulator.
def apply_delay_rules(self, now: ClockTime, event: list[AlgorithmEvent]) -> list[TimedAlgorithmEvent]:
    # Apply any necessary delay rules to the given algorithm events before processing them.

def process_due_algorithm_events(self, now: ClockTime) -> tuple[list[AlgoOrder], list[AlgoOrder]]:
    # Process any algorithm events that are due at the current time and return execution deltas (fills and cancellations).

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
def on_order_filled(self, now: ClockTime, order: AlgoOrder) -> None:
    # Callback synchronously triggered when an order is partially or fully filled.
    
def on_order_canceled(self, now: ClockTime, order: AlgoOrder) -> None:
    # Callback synchronously triggered when an order is canceled.

def process(self, now: ClockTime, visible_market_state: MarketState) -> list[AlgorithmEvent]:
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
