# Dynamic Inventory Bounds in High-Frequency and Mid-Frequency Trading

This document details the design and implementation of **Dynamic Inventory Bounds** (position control bands) and passive market-making strategies parameterized by price deviation and volume. It incorporates the theoretical frameworks and terminology established by Avellaneda & Stoikov (2008) and Guéant, Tapia & Lehalle (2012) to serve as a self-contained instruction guide for remote implementations.

---

## 1. Core Architectural Principles

When implementing this strategy, the remote agent must adhere to three fundamental design constraints:

1.  **Passive Quoting (No Crossing the Spread)**: 
    Under standard operating conditions, the strategy must **never** execute aggressively (no market orders or marketable limit orders). The model is designed to capture the spread by passively placing limit bids and asks on the book.
2.  **Volume-Scaled Fair Value Model**: 
    The reference price is not a static average. It uses a **Volume-Scaled Exponentially Weighted Moving Average (EWMA)** where the smoothing/adaptation speed is dynamically scaled by trading volume activity. This prevents the model from lagging during high-activity breakouts.
3.  **Active Inventory Feedback Loop**: 
    The strategy relies on a feedback loop between the current inventory (position size) and the quote placement. The quoting prices must automatically skew to discourage further fills in the direction of the inventory accumulation.

---

## 2. Theoretical Foundation & Academic References

This framework is built upon the classic optimal market-making models in quantitative finance:

1.  **Avellaneda-Stoikov (A-S) Model**:
    *   *Reference*: Avellaneda, M., & Stoikov, S. (2008). "High-frequency trading in a limit order book." *Quantitative Finance*, 8(3), 217-224.
    *   *Core Concept*: Introduces the **Reservation Price** ($R$), which is the subjective fair value of the asset adjusted for the dealer's inventory risk.
2.  **Guéant-Tapia-Lehalle (GTL) Model**:
    *   *Reference*: Guéant, O., Tapia, J., & Lehalle, C. A. (2012). "Dealing with the inventory risk: a solution to the market making problem." *Mathematics and Financial Economics*, 6(4), 259-277.
    *   *Core Concept*: Solves the utility maximization problem over finite horizons, providing closed-form approximations for optimal bid/ask spreads relative to inventory.

---

## 3. Mathematical Formulation

### A. Volume-Scaled Reference Price
We track the short-term volume ($V_{\text{short}}$) and long-term average volume ($V_{\text{long}}$) to compute the normalized volume ratio ($n_{\text{vol}}$):

$$n_{\text{vol}} = \frac{V_{\text{short}}}{V_{\text{long}}}$$

The smoothing factor $w_{\text{fact}}$ for the log mid-price EWMA ($w$) is scaled by $n_{\text{vol}}$:

$$w_{\text{fact}} = \exp\left(-\frac{dt \cdot n_{\text{vol}}}{w_{\text{tau}}}\right)$$
$$w_t = w_{\text{fact}} \cdot w_{t-1} + (1 - w_{\text{fact}}) \cdot \ln(P_{\text{mid}})$$

When trading activity spikes ($n_{\text{vol}} > 1$), the smoothing factor adapts much faster to prevent lagging.

### B. Inventory Feedback Loop (Reservation Price)
In the classical A-S and GTL models, optimal quotes are centered around the reservation price $R(s, q)$ rather than the mid-price:

$$R(s, q) = \exp(w_t) - q \cdot \gamma \cdot \sigma^2 \cdot \exp(w_t)$$

where:
*   $q$ is the current position (inventory).
*   $\gamma$ is the inventory risk aversion parameter.
*   $\sigma$ is the volatility of the asset (standard deviation of log price returns).

If $q > 0$ (long position), the reservation price skews downward, lowering both the bid and ask quotes. This makes your ask more competitive (easier to sell and offload) and your bid less competitive (harder to buy and accumulate more).

### C. Spline Bound Target Position
We invert the reservation price relationship to define target inventory boundaries $Q_{\text{upper}}(x)$ and $Q_{\text{lower}}(x)$ as a function of the price deviation $x = P_{\text{market}} - s$. Under hard position limits $+M_L$ and $-M_S$, the target inventory is a first-degree linear spline (**SplineBound**) defined by knot points:

$$Q(x) = \max \left( -M_S, \; \min \left( M_L, \; -\frac{x}{\gamma \sigma^2} \right) \right)$$

```
       Target Position (q)
             ^
             |       Max Long (+M_L)
   ==========o------------------------ Q_upper(x) (Upper Bound Knot)
   \         |                       \
    \        |                        \  Safe Corridor
     \       |                         \ (Passive Quoting)
      \------o==========================\=== Q_lower(x) (Lower Bound Knot)
             |                          \
             |       Max Short (-M_S)    \
  -----------+-----------------------------> Price Deviation (x = P - s)
             |
```

The knot points for the spline are defined by the transition thresholds:
*   Left Knot (max long threshold): $x_{\text{long}} = -M_L \gamma \sigma^2$
*   Right Knot (max short threshold): $x_{\text{short}} = M_S \gamma \sigma^2$

---

## 4. Passive Quoting Execution (No Crossing the Spread)

The strategy places passive limit orders relative to the reservation price:
*   **Bid Price**: $P_{\text{bid}} = \min\left( \text{round}(R \cdot \exp(-\Delta_{\text{log}})), \; P_{\text{best\_bid}} \right)$
*   **Ask Price**: $P_{\text{ask}} = \max\left( \text{round}(R \cdot \exp(\Delta_{\text{log}})), \; P_{\text{best\_ask}} \right)$

where $\Delta_{\text{log}}$ is the half-width spread in log space (scaled by volatility $\sigma$).

*Note: The use of `min` with `best_bid` and `max` with `best_ask` ensures our orders are always passive limit orders resting on the book. We do not cross the spread unless executing emergency risk liquidation at the extreme outer limits of the Spline Bounds.*

---

## 5. Python Reference Template (For Remote Implementation)

Below is a generic Python class illustrating how to construct and evaluate these dynamic bounds inside an event-driven backtesting strategy.

```python
import math
from typing import List, Tuple

class SplineBound:
    def __init__(self, points: List[Tuple[float, float]]):
        """
        points: List of knot points (deviation, position_limit) sorted by deviation ascending.
        Example: [(-100, 50), (-10, 50), (10, -50), (100, -50)]
        """
        self.points = sorted(points, key=lambda p: p[0])

    def evaluate(self, deviation: float) -> float:
        if not self.points:
            return 0.0
        
        # Clamp to bounds if out of range
        if deviation <= self.points[0][0]:
            return self.points[0][1]
        if deviation >= self.points[-1][0]:
            return self.points[-1][1]
        
        # Perform linear spline interpolation
        for i in range(len(self.points) - 1):
            x0, y0 = self.points[i]
            x1, y1 = self.points[i+1]
            if x0 <= deviation <= x1:
                t = (deviation - x0) / (x1 - x0)
                return y0 + t * (y1 - y0)
        return 0.0

class DynamicPositionController:
    def __init__(self, max_long: float, max_short: float, half_width: float):
        self.max_long = max_long
        self.max_short = max_short
        self.half_width = half_width

        # Define Q_upper: allows max long when cheap, scales down to short limit when expensive
        self.upper_bound_curve = SplineBound([
            (-float('inf'), max_long),
            (-half_width, max_long),
            (half_width, -max_short),
            (float('inf'), -max_short)
        ])

        # Define Q_lower: mirrors upper bound, shifted slightly or with same anchors
        self.lower_bound_curve = SplineBound([
            (-float('inf'), max_long),
            (-half_width, max_long),
            (half_width, -max_short),
            (float('inf'), -max_short)
        ])

    def get_action(self, current_price: float, fair_value: float, current_position: float) -> Tuple[str, float]:
        """
        Returns action ('BUY', 'SELL', 'HOLD') and the size of the adjustment.
        """
        deviation = current_price - fair_value
        q_upper = self.upper_bound_curve.evaluate(deviation)
        q_lower = self.lower_bound_curve.evaluate(deviation)

        if current_position < q_lower:
            # Under-exposed: Buy to reach the lower bound corridor (passive bid sizing)
            size_to_buy = q_lower - current_position
            return "BUY", size_to_buy
        
        elif current_position > q_upper:
            # Over-exposed: Sell to reach the upper bound corridor (passive ask sizing)
            size_to_sell = current_position - q_upper
            return "SELL", size_to_sell
        
        return "HOLD", 0.0
```
