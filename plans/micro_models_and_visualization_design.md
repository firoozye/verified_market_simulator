# Micro-Models and Grafana Visualization Design Plan

This plan outlines the implementation of tick-level microstructural models on the fast-execution path and defines the database exporting structure for Grafana dashboard integration.

---

## 1. Fast vs. Slow Analytics: Feature Partitioning

To maintain sub-microsecond latency on the hot path, features are partitioned strictly by their calculation complexity and execution frequency:

| Dimension | Slow-Signal Engine (Asynchronous) | Fast-Execution Engine (Tick-Level) |
| :--- | :--- | :--- |
| **Frequency** | Periodic (e.g., 30-second intervals) | Tick-by-tick (microsecond events) |
| **Input Data** | Accumulated trading volume, bar histories | L3 queue changes, trades, order book top levels |
| **Features** | Log price EWMA, rolling variance, hazard rates | Order Flow Imbalance (OFI), queue position ($Q_{\text{ahead}}$) |
| **Outputs** | Target pricing corridors, volatility skews | Quote updates, immediate order cancels/replacements |

---

## 2. Micro-Models Architecture

We introduce a dedicated module `Micro_models` to house the lightweight, hot-path estimators. These models run inline with the fast quoter loop using the latest market book and the slow corridor parameters.

```
                      ┌────────────────────────────────────────┐
                      │            Fast Quoter Loop            │
                      └──────────────────┬─────────────────────┘
                                         │
                 ┌───────────────────────┼───────────────────────┐
                 ▼                       ▼                       ▼
     ┌───────────────────────┐ ┌───────────────────────┐ ┌───────────────────────┐
     │  Queue Position (QPE) │ │ Fill Probability (FP) │ │  Expected Value (EV)  │
     │  - Tracks Q_ahead     │ │ - Combines Q_ahead &  │ │ - Evaluates NPV of LO │
     │  - Proportional cancel│ │   top book OFI        │ │ - Cancels if NPV < 0  │
     └───────────────────────┘ └───────────────────────┘ └───────────────────────┘
```

### 1. Queue Position Estimator (QPE)
Tracks your order's position relative to resting volume.
*   **State**: `{ queue_ahead : int; queue_total : int }`
*   **Update rules**:
    *   *Trade at our price*: `queue_ahead <- max 0 (queue_ahead - trade_size)`
    *   *Cancel at our price*: `queue_ahead <- queue_ahead - cancel_size * (queue_ahead / queue_total)`
    *   *Book total volume change*: `queue_total <- new_level_volume`

### 2. Fill Probability Model (FP)
Estimates the probability $P_{\text{fill}}$ of receiving a fill over a short horizon $\Delta t$, modeled as a survival function based on queue position and immediate top-of-book Order Flow Imbalance (OFI):
$$P_{\text{fill}}(Q_{\text{ahead}}, \text{OFI}) = \exp \left( -\lambda \cdot \frac{Q_{\text{ahead}}}{1.0 + \text{OFI}} \right)$$
where $\lambda$ is the baseline queue consumption rate provided by the slow corridor.

### 3. Expected Value of Limit Order (EV)
Computes the net present value ($NPV$) of keeping a resting quote on the book:
$$E[NPV_{\text{LO}}] = P_{\text{fill}} \cdot (P_{\text{mid}} + \alpha_{\text{drift}} - P_{\text{order}}) - (1.0 - P_{\text{fill}}) \cdot \text{OpportunityCost}$$
If $E[NPV_{\text{LO}}] < 0.0$, the fast quoter immediately routes a cancel instruction.

---

## 3. Visualization and Grafana Integration

To display backtest telemetry on a Grafana dashboard, we log simulation state changes to a lightweight database (SQLite) or structured timeseries files (InfluxDB line protocol).

### 1. Database Schema (SQLite/PostgreSQL)
We export metrics at a configurable sampling frequency (e.g., every 100 milliseconds of simulation time) to a `backtest_metrics` table:

```sql
CREATE TABLE backtest_metrics (
    timestamp_ns BIGINT PRIMARY KEY,
    ticker VARCHAR(10) NOT NULL,
    mid_price DOUBLE PRECISION NOT NULL,
    bid_price INT NOT NULL,
    ask_price INT NOT NULL,
    position INT NOT NULL,
    realized_pnl DOUBLE PRECISION NOT NULL,
    unrealized_pnl DOUBLE PRECISION NOT NULL,
    slippage_ticks INT NOT NULL,
    queue_ahead INT NOT NULL,
    fill_probability DOUBLE PRECISION NOT NULL
);
```

### 2. Grafana Connection
1.  **SQLite/PostgreSQL DataSource**: Add the database file or server as a standard SQL data source in Grafana.
2.  **Dashboard Configuration**: Create Grafana panels plotting:
    *   *PnL Over Time*: Line chart tracking `realized_pnl` and `unrealized_pnl`.
    *   *Inventory Skew*: Bar chart showing `position` boundaries.
    *   *Spread & Mid*: Time-series chart overlaying `mid_price`, `bid_price`, and `ask_price` to visualize quoting tighteness.
