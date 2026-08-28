# Academic Research Paper Plan: Verified Market Simulators and Gateways

This document outlines the roadmap and novel research angles for transforming the Verified Market Simulator (VMS) project into a peer-reviewed academic publication.

---

## 1. Context and Existing Literature

Existing research on formal verification in finance is highly restricted. Most papers focus on:
* **Static Call Auctions**: Verifying that a single call auction matches supply and demand fairly (e.g., formalizing double auctions).
* **Smart Contracts**: Proving security properties of Ethereum Solidity contracts (e.g., ERC-20 invariants, reentrancy prevention).
* **Static Book Data Structures**: Verifying simple insertions/deletions on binary trees in Coq, isolated from real-time execution loops.

### The Research Gap
There is virtually no literature on verifying **real-time, low-latency execution loops** where an active, stateful trading strategy interacts with high-density Level 2/3 feeds at microsecond speeds. VMS bridges this gap.

---

## 2. Four Novel Research Angles

### Angle A: The Decoupled Risk Gate Refinement (Defense-in-Depth)
* **Core Idea**: It is practically impossible to verify a proprietary trading strategy because the alpha logic uses machine learning or complex float matrices and changes constantly.
* **Contribution**: We show that you do not need to verify the complex strategy. Instead, we formalize a **Pre-Trade Risk Firewall** (`risk_gate.ml`) at the gateway interface. We prove in Rocq that regardless of rogue upstream strategy updates or corrupt inputs, the firewall mathematically guarantees that the output orders entering the exchange never violate position limits.

### Angle B: Formalizing the L2/L3 Feed Abstraction
* **Core Idea**: High-frequency quoter algorithms need to toggle between L3 (order-by-order queue tracking) and L2 (aggregated depth) feeds depending on exchange capabilities.
* **Contribution**: We formalize a unified `OrderBook` signature. We prove strategy correctness once using abstract signature axioms in Rocq, and then prove that both the L2 and L3 book implementations refine this abstract model. This shows how verification can be decoupled from the physical representation of market data.

### Angle C: Lock-Free Concurrency and Formal Verification in OCaml 5
* **Core Idea**: Most verified languages (like Coq extraction to Haskell/OCaml) compile to single-threaded code or rely on slow locks.
* **Contribution**: We demonstrate how to verify safety invariants on top of OCaml 5's new multicore memory model. We analyze how lock-free atomic pointer swaps (`Atomic.t` mailboxes) pass state telemetry across parallel CPU domains safely without violating verification boundaries.

### Angle D: Bridging the Verification-Performance Divide
* **Core Idea**: There is a common assumption in systems engineering that formal verification requires heavy run-time extraction overhead, degrading speed.
* **Contribution**: We present empirical benchmarks showing that the verified VMS engine processes over **13.6 million messages in 7.30 seconds** (1.86 million messages/second) on a commodity cluster, demonstrating that mathematical safety is compatible with sub-microsecond latency.

---

## 3. Proposed Paper Structure

* **Abstract**: Decoupling execution speed from safety constraints in HFT. Introducing the verified risk gateway and 1.86M msg/sec multicore simulator.
* **Section 1: Introduction**: Knight Capital disaster as motivation; process safety vs. structural safety.
* **Section 2: System Architecture**: The decoupled modular design (Market Data, Signal Engine, Risk Gate, Order Router).
* **Section 3: Formal Specification**: Representing the risk boundaries and order book types in Rocq (Coq).
* **Section 4: Safety Proofs**: The inductive theorem `check_order_size_bounds_safe` and state invariants.
* **Section 5: Performance Evaluation**: Parallel CPU domain benchmarks on the UCL CS cluster.
* **Section 6: Related Work**: Comparing against smart contract verification and static auction proofs.
* **Section 7: Conclusion & Future Work**: Integrating AI-provers (Lean) and verifying probability-of-fill models.

---

## 4. Target Venues
* **ACM SIGPLAN (POPL / ICFP)**: Focusing on the programming language and compilation aspect (functors, Rocq verification, OCaml 5 multicore).
* **IEEE/ACM International Conference on Formal Methods (FM)**: Focusing on the practical system verification and low-latency safety guarantees.
* **Journal of Financial Computing / Quantitative Finance**: Focusing on the algorithmic risk mitigation and market simulator fidelity.
