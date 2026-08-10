# End-of-Day (EOD) Close-Out and Trajectory-Tracking Liquidation Design Plan

This plan details the implementation of a scheduled EOD close-out engine. Instead of aggressively dumping inventory at 15:45:00 (which incurs heavy market impact and pays the full spread), we leverage the existing `Exec_utils.AlmgrenChriss` module to compute an optimal liquidation trajectory and use a tracking-error fallback to sweep when the strategy falls behind schedule.

---

## 1. Optimal Trajectory Generation

We define a 15-minute close-out window (from 15:45:00 to 16:00:00). We discretize this window into $N = 15$ steps of 1 minute each (or $N = 90$ steps of 10 seconds).

1.  **Initial State**: At $t = \text{15:45:00}$, we capture the strategy's current position $Q_0$.
2.  **Parameters**: We construct the `AlmgrenChriss.trajectory_params`:
    *   `total_volume` = $Q_0$
    *   `total_steps` = $N$
    *   `risk_aversion` = `risk_aversion` parameter (e.g. 0.05)
    *   `volatility` = current estimated price variance $pvar$ from the slow signal.
3.  **Trajectory**: We compute the target position list:
    $$\mathcal{T} = [Q^*_0, Q^*_1, \dots, Q^*_N]$$
    where $Q^*_0 = Q_0$ and $Q^*_N = 0$.

---

## 2. Trajectory-Tracking Execution Engine

During the close-out window, the strategy trades off passive market making (earning the spread) with aggressive crossing (minimizing tracking error relative to $\mathcal{T}$).

```
                      (On Every Wakeup in Close-Out Window)
                                        │
                                        ▼
                         Calculate target Q*_j for step j
                                        │
                                        ▼
                      Compare actual position Q_t with Q*_j
                                        │
             ┌──────────────────────────┴──────────────────────────┐
             ▼ (Within Tolerance |Q_t - Q*_j| <= theta)             ▼ (Fell Behind |Q_t - Q*_j| > theta)
    Passive Quoting Mode                                    Aggressive Crossing Mode
    - Quote at bid/ask to encourage fill                    - Cancel passive orders
    - Stay on schedule passively                            - Send crossing sweep for difference: (Q_t - Q*_j)
```

### 1. Passive Quoting Mode
If the actual position $Q_t$ is close to the target $Q^*_j$ (i.e. $|Q_t - Q^*_j| \le \theta$, where $\theta$ is a tracking tolerance, e.g. 20 shares):
*   The strategy quotes passively at the `best_bid` (to buy back if short) or `best_ask` (to liquidate if long).
*   By quoting passively, it captures the spread and avoids execution slippage.

### 2. Aggressive Crossing Mode (Fallback)
If the strategy fails to get filled passively and falls behind the optimal schedule (i.e. $|Q_t - Q^*_j| > \theta$):
*   The strategy cancels its passive quotes.
*   It sends an immediate crossing order (aggressive limit order at best ask to buy, or best bid to sell) to trade the difference $\Delta Q = Q^*_j - Q_t$ directly, forcing the position back to the Almgren-Chriss schedule.

### 3. Hard Close-Out at Final Step
At the final step $j = N$ (corresponding to $t = \text{16:00:00}$):
*   The target $Q^*_N = 0$.
*   Any remaining inventory $Q_t \neq 0$ is immediately cleared via an aggressive crossing order to guarantee a flat position at market close.

---

## 3. MtM PnL Reporting Updates

To track performance before implementing active close-out, both runners will print the **True Net PnL (Mark-to-Market)**:
$$\text{Net PnL} = \text{Realized Cash PnL} + q \cdot P_{\text{mid}}$$

At the end of the simulation, the final metrics print:
```
=== Simulation Finished ===
Processed Messages: 2505787
Final Realized Cash PnL: 111767.91 USD
Final Position: -426 shares
Position Valuation (MtM): -110760.00 USD
True Net PnL (Mark-to-Market): 1007.91 USD
Total Slippage: -3006750 ticks
```
