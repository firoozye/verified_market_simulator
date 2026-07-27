# Dawson Function Sizing in Stationary Mean-Reversion Strategies

This document details the mathematical framework for using the **Dawson function** (Dawson's integral) to govern optimal position sizing in high-frequency mean-reversion trading. It establishes the relationship between first-passage times of an Ornstein-Uhlenbeck process, the optimal Sharpe ratio entry threshold, and the use of the Dawson function as a natural stop-loss mechanism.

---

## 1. Modeling the Price Spread as an Ornstein-Uhlenbeck Process

In statistical arbitrage and mean-reversion trading, we model the price deviation (or spread) $X_t = P_t - P_{\text{ref}}$ as a stationary, continuous-time **Ornstein-Uhlenbeck (OU) process**:

$$dX_t = -\theta X_t dt + \sigma dW_t$$

Where:
*   $\theta > 0$ is the rate of mean reversion (speed of adjustment).
*   $P_{\text{ref}}$ is the long-term equilibrium price (or rolling EWMA).
*   $\sigma$ is the instantaneous volatility of the noise term.
*   $W_t$ is a standard Brownian motion.

Since $\theta > 0$, the process is stationary and possesses a long-term asymptotic normal distribution with mean 0 and variance:

$$\sigma_p^2 = \text{Var}(X_t) = \frac{\sigma^2}{2\theta}$$

Here, $\sigma_p$ is the **stationary standard deviation** of the price spread.

---

## 2. First-Passage Times and optimal Sharpe Ratio

A standard mean-reversion strategy enters a position when the deviation $X_t$ reaches an entry threshold $x$, and exits when the price reverts back to the mean (first-passage to $0$).

The trade duration is governed by the **expected first-passage time (FPT)** of the OU process from $x$ to $0$:

$$\mathbb{E}[T(x \to 0)] = \frac{\sqrt{\pi}}{\theta} \int_0^{\frac{x \sqrt{\theta}}{\sigma}} e^{y^2} \text{erf}(y) dy$$

This expectation can be expressed analytically using the imaginary error function $\text{erfi}(z)$ or **Dawson's integral**. 

By optimization of the trade profile (balancing the profit per trade against the expected duration of the trade to maximize the annualized Sharpe Ratio), the optimal entry threshold $x^*$ is derived as:

$$x^* \approx 1.06 \, \sigma_p$$

Where $\sigma_p$ is the stationary standard deviation. Entering trades when $|X_t| < x^*$ yields sub-optimal profits relative to holding time, whereas waiting for $|X_t| > x^*$ reduces trade frequency too severely, lowering the annualized Sharpe.

---

## 3. Position Sizing: The Dawson Function

Standard linear position sizing ($Q(x) = a \cdot x$ for $a < 0$) has a critical flaw: it increases exposure indefinitely as the price moves against the trader. If the mean-reversion regime breaks and the asset starts trending, a linear controller accumulates massive losing positions, causing severe drawdowns.

To resolve this, we employ the **Dawson function** (Dawson's integral), denoted as $D_+(z)$:

$$D_+(z) = e^{-z^2} \int_0^z e^{t^2} dt$$

### Mathematical Properties of the Dawson Function:
1.  **Linear near the origin**: For small deviations $z \approx 0$, $D_+(z) \approx z$. The strategy behaves like a standard linear mean-reverter.
2.  **Global Maximum**: The function reaches a peak value of approximately $0.541044$ at exactly $z \approx 0.92411$.
3.  **Asymptotic Decay**: For large deviations $z \to \infty$, the function decays as $D_+(z) \approx \frac{1}{2z}$. 

```
          Target Position
                 ^
                 |      Peak Position (Max Long)
                 |        / \
                 |       /   \
                 |      /     \
  ---------------+-----+-------+------------> Price Deviation (x)
                 |    /         \
                 |   /           \_______  Natural Stop-loss (Decay to 0)
                 |  /
                 v
```

### Implementing the Controller:
We scale the input deviation $x$ so that the peak of the Dawson function aligns exactly with the optimal entry threshold $x^* = 1.06 \, \sigma_p$:

$$z = \frac{x}{1.06 \, \sigma_p} \cdot 0.92411$$

The target position $Q(x)$ is defined as:

$$Q(x) = - \text{sign}(x) \cdot M \cdot \frac{D_+(|z|)}{D_+(0.92411)}$$

Where $M$ is the maximum capped position size.

### Risk Control (Natural Stop-Loss):
*   When the deviation is small ($|x| < 1.06 \, \sigma_p$), position size scales up with deviation.
*   When the deviation reaches the optimal threshold ($|x| = 1.06 \, \sigma_p$), we hold our maximum position $M$.
*   If the deviation continues to widen ($|x| > 1.06 \, \sigma_p$), the process is likely trending. The Dawson function naturally decays, reducing the target position size back toward 0. This acts as a mathematical stop-loss that automatically liquidates exposure without requiring hard threshold cuts.

---

## 4. Corridor and Execution Logic

To prevent trading on minor fluctuations, we build an execution corridor around the target Dawson curve:

$$Q_{\text{upper}}(x) = \min(M, \; Q(x) + \text{buffer})$$
$$Q_{\text{lower}}(x) = \max(-M, \; Q(x) - \text{buffer})$$

Where $\text{buffer}$ represents the dead-band width.

### Execution Rules:
*   If current position $q < Q_{\text{lower}}(x)$: Submit **BUY** order at the best ask for size $Q_{\text{lower}}(x) - q$.
*   If current position $q > Q_{\text{upper}}(x)$: Submit **SELL** order at the best bid for size $q - Q_{\text{upper}}(x)$.
*   If $Q_{\text{lower}}(x) \le q \le Q_{\text{upper}}(x)$: **HOLD** (do not submit corrective orders).
