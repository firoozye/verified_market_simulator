# Release Strategy Matrix: VMS Codebase

This matrix defines the distribution boundaries for the Verified Market Simulator (VMS). It maps out what is included in the current release (for tomorrow's presentation), what is proposed to add immediately, what will be included in the subsequent public release (accompanying the academic paper and classroom teaching), and what must remain strictly private.

| Component / Module | Current Release (Presentation Tomorrow) | Immediate Additions (Propose to Add Now) | Subsequent Release (Academic & Classroom) | Private / Proprietary (Never Released) |
| :--- | :--- | :--- | :--- | :--- |
| **Risk Firewall** | Simple `check_order_size` (enforces limit on a single order size). | Recursive `process_orders` (enforces limit across sequences of orders). | Dynamic inventory bounds check relative to optimal target positions. | N/A |
| **Rocq Proofs** | `check_order_size_bounds_safe` (one-off position limit bound). | Inductive `process_orders_bounds_safe` (sequence bounds safety). | Abstract signature specifications and verified risk gate properties. | N/A |
| **Corridor Protocol** | Old 3-field integer corridor representation. | N/A | Upgraded 48-byte corridor supporting standard policy variants (AS, CJ, AC, TWAP, VWAP) and OCaml/Python serialization. | Proprietary execution policies and custom private stubs. |
| **Order Book** | N/A | N/A | Abstract signature `Order_book.S`, standard `L3Book`, `L2Book`, and optimized `L2FlatBook` (flat-array buffer). | Microstructure toxicity filters (OFI, VPIN) and non-linear fill models. |
| **Trader Netting** | N/A | N/A | Unified `Trader` aggregator netting multiple strategy quotes. | N/A |
| **Core Pinning** | N/A | N/A | C FFI bindings (`affinity.c`/`affinity.ml`) for physical CPU pinning. | N/A |
| **Risk & Volatility** | N/A | N/A | N/A | Rolling EWMC covariance coordinator, rolling volatility, and alpha signals. |
| **Visualizations** | N/A | N/A | SQLite backtest metrics telemetry database exporter. | Custom Grafana dashboards and cluster deployment scripts. |
| **Market Data** | N/A | N/A | Mock synthetic LOBSTER message generator and README download guidelines. | Production LOBSTER `.tvms` files and private CSV loaders. |
