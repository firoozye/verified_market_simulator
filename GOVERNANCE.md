# Open Research Market Infrastructure Governance Model

## 1. Overview
The **Verified Market Simulator (VMS)** is a formally verified, functional limit order book matching engine designed for high-performance financial econometrics, market microstructure research, and algorithmic trading backtesting. 

VMS is governed as an open research infrastructure project. Its primary goal is to provide a zero-tax, formally verified matching engine whose core algorithms are mathematically proven in **Rocq (Coq)** and extracted to native OCaml.

## 2. Core Principles
- **Functional Core, Imperative Shell (FCIS):** All order matching logic, level-volume tracking, and tree operations MUST reside within pure functional modules verified by mechanised proofs.
- **Data Provenance as a First-Class API:** Every state mutation or inferred event MUST carry explicit, immutable lineage metadata declaring its transformation type (`Observed`, `Inferred`, `Synthesized`, `Corrected`).
- **Zero-Tax Verification:** Formal verification MUST NOT introduce runtime latency overhead compared to unverified C/C++ baselines.
- **Separation of Open Infrastructure and Commercial Suite:** Open-source research infrastructure (`verified_market_simulator`) is maintained under the MIT license, while enterprise multi-exchange routing and proprietary execution gateways (`vms-plus`) are maintained independently.

## 3. Decision-Making & Technical Steering Committee (TSC)
Project direction and technical standards are set by the Technical Steering Committee.
- **Maintainers:** Maintainers have write access to repository branches and review all proposed Coq proofs, OCaml modules, and preprocessors.
- **RFC Process:** Any structural modification to the canonical event model, proof architecture, or dense binary serialization format (`.tvms`) MUST be proposed via an RFC document in `docs/` prior to implementation.

## 4. Code & Formal Proof Contribution Requirements
1. **Proof Homomorphism:** Any performance optimization introduced to order queues (such as size-augmented trees or fast-path indexing) MUST include a formal Coq proof establishing equivalence with the abstract specification (`SizeAugmentedQueueProofs.v`).
2. **Mechanised Validity Preservations:** Top-level theorems MUST demonstrate that processing new event types preserves global order book invariants (`ValidBook`).
3. **Differential Testing:** Every pull request containing engine modifications MUST pass the reference differential test suite (`test_reference_differential.ml`), verifying 100% equivalence against the pure unoptimized reference engine (`Reference_engine.ml`).

## 5. Security & Vulnerability Disclosure Protocol
Vulnerabilities, state corruption bugs, or queue invariant violations should be reported privately to the maintenance team. Security patches are prioritized and released alongside machine-readable TCB verification reports (`tcb_coverage_report.json`).
