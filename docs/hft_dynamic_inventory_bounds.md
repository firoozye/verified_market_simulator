# Dynamic Inventory Bounds in High-Frequency and Mid-Frequency Trading

This document details the design and implementation of **Dynamic Inventory Bounds** (also known as position control bands) parameterized by price deviation. It incorporates the theoretical frameworks and terminology established by Avellaneda & Stoikov (2008) and Guéant, Tapia & Lehalle (2012) to serve as a self-contained instruction guide for remote implementations.

---

## 1. Theoretical Foundation & Academic References

This framework is built upon the classic optimal market-making models in quantitative finance:

1.  **Avellaneda-Stoikov (A-S) Model**:
    *   *Reference*: Avellaneda, M., & Stoikov, S. (2008). "High-frequency trading in a limit order book." *Quantitative Finance*, 8(3), 217-224.
    *   *Core Concept*: Introduces the **Reservation Price** ($R$), which is the subjective fair value of the asset adjusted for the dealer's inventory risk.
2.  **Guéant-Tapia-Lehalle (GTL) Model**:
    *   *Reference*: Guéant, O., Tapia, J., & Lehalle, C. A. (2012). "Dealing with the inventory risk: a solution to the market making problem." *Mathematics and Financial Economics*, 6(4), 259-277.
    *   *Core Concept*: Solves the utility maximization problem over finite horizons, providing closed-form approximations for optimal bid/ask spreads relative to inventory.

---

## 2. Standard Terminology

To maintain alignment with quantitative literature, the following notation is used:
*   $s$: Current mid-price (or reference fair value $P_{\text{ref}}$).
*   $q$: Current inventory (position size).
*   $\gamma$: Inventory risk aversion parameter.
*   $\sigma$: Volatility of the underlying asset price.
*   $R(s, q)$: The **Reservation Price** (indifference price) at which the trader is neutral to holding their current inventory:
    $$R(s, q) = s - q \gamma \sigma^2$$
*   $\delta^a, \delta^b$: Quoting offsets (spreads) for the ask and bid quotes relative to the mid-price.
*   $M_L, M_S$: Maximum allowable long and short inventory limits (caps).

---

## 3. Mathematical Equivalence: Reservation Price to Spline Bounds

In the classical A-S and GTL models, optimal quotes are centered around the reservation price $R(s, q)$ rather than the mid-price $s$. If the current market price (or bid/ask) deviates from the reservation price, it induces an imbalance that drives execution. 

We can invert this relationship to express the **target inventory $q$** as a function of the price deviation $x = P_{\text{market}} - s$:

$$q = -\frac{x}{\gamma \sigma^2}$$

This demonstrates that target inventory is a linear function of the price deviation, scaled by the risk aversion $\gamma$ and volatility variance $\sigma^2$. 

To prevent unbounded position sizes, we enforce hard position limits $+M_L$ and $-M_S$. The resulting target inventory curve $Q(x)$ is a capped linear function:

$$Q(x) = \max \left( -M_S, \; \min \left( M_L, \; -\frac{x}{\gamma \sigma^2} \right) \right)$$

This capped linear relationship is mathematically represented as a **first-degree linear spline (SplineBound)** defined by knot points:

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

The knot points for the spline are defined by the transition thresholds where the position reaches its limits:
*   Left Knot (max long threshold): $x_{\text{long}} = -M_L \gamma \sigma^2$
*   Right Knot (max short threshold): $x_{\text{short}} = M_S \gamma \sigma^2$

---

## 4. Spline Bound (Knot Points) Definition

In practice, the boundary curves $Q_{\text{upper}}(x)$ and $Q_{\text{lower}}(x)$ are represented as **SplineBound** functions defined by a grid of key coordinate points (knot points) representing the target inventory corridor:

$$\text{Curve} = \big[ (x_{-\infty}, q_{\text{max}}), \; (x_1, q_1), \; \dots, \; (x_n, q_n), \; (x_{+\infty}, q_{\text{min}}) \big]$$

To evaluate the bound for a given price deviation $x$:
1. If $x \le x_1$, return $q_{\text{max}}$.
2. If $x \ge x_n$, return $q_{\text{min}}$.
3. If $x_k \le x < x_{k+1}$, perform linear spline interpolation:
   $$Q(x) = q_k + (q_{k+1} - q_k) \cdot \frac{x - x_k}{x_{k+1} - x_k}$$

---

## 5. Execution and Quoting Logic

At each event tick or timer wakeup, the strategy:
1. Calculates the current price deviation: $x = P_{\text{current}} - s$.
2. Evaluates the bounds: $q_{\text{upper}} = Q_{\text{upper}}(x)$ and $q_{\text{lower}} = Q_{\text{lower}}(x)$.
3. Measures the current position $q$.

### Action Rules
*   **Under-exposed ($q < q_{\text{lower}}$)**: 
    *   The current position is below the safe corridor. The strategy must **buy** to cover.
    *   Target buy size: $\Delta q = q_{\text{lower}} - q$.
    *   Execution: Execute aggressively (crossing the spread to buy immediately at the best ask) or passively (placing a bid at or near the best bid).
*   **Over-exposed ($q > q_{\text{upper}}$)**:
    *   The current position is above the safe corridor. The strategy must **sell**.
    *   Target sell size: $\Delta q = q - q_{\text{upper}}$.
    *   Execution: Execute aggressively (selling at the best bid) or passively (offering at the best ask).
*   **Within Corridor ($q_{\text{lower}} \le q \le q_{\text{upper}}$)**:
    *   No corrective action needed. The strategy can run passive market-making orders (bid at best bid, ask at best ask) to earn the spread, confident that inventory risk is bounded.

---

## 6. Python Reference Template (For Remote Implementation)

Below is a generic Python class illustrating how to construct and evaluate these dynamic bounds inside an event-driven backtesting strategy.

```python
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
            # Under-exposed: Buy to reach the lower bound corridor
            size_to_buy = q_lower - current_position
            return "BUY", size_to_buy
        
        elif current_position > q_upper:
            # Over-exposed: Sell to reach the upper bound corridor
            size_to_sell = current_position - q_upper
            return "SELL", size_to_sell
        
        return "HOLD", 0.0
```
