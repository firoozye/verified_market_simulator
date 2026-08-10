
  Evaluating Bot Vulnerabilities

  I'm now diving into the common pitfalls of market-making bots, particularly the ones highlighted in the tweets. The focus is now on understanding how these bots might lose money,
  specifically considering noob errors like failing to dynamically adjust reservation prices or the problems inherent in slow signal processing. I'm focusing on how the system I designed
  addresses these issues, and comparing the bot to my system. I'm considering inventory penalties and queue priority in the existing bot.
  The Twitter threads outline the classic pitfalls of basic, auto-generated market-making bots, which typically lose 0.75 basis points per trade on average—and up to 2.25 basis points when
  factoring in tail events. These "noob errors" arise from a combination of adverse selection, latency arbitrage, queue position loss, static spread pricing, and lack of inventory
  management.

  First, adverse selection occurs when a market maker is filled by informed traders during a strong price trend. If a bot quotes symmetrically around the mid-price without adapting to its
  accumulated inventory, it will continuously sell into a rising market or buy during a sell-off. Our strategy in mean_reversion_strategy.ml avoids this by shifting the reservation price
  using the
  running price variance and the active position. When we are short, our quotes shift higher, making it harder to sell more and easier to buy back, which actively prevents us from feeding
  toxic flow.

  Second, latency arbitrage is a major leak. Slower bots constructed in high-level scripting languages cannot process book changes and send cancellations fast enough when the inside market
  shifts. Arbitrageurs pick off these stale quotes before the cancellation request reaches the exchange. Our simulator is built in OCaml, allowing sub-microsecond tick-to-trade latency,
  and we decouple the execution path from the slow signal calculations in decoupled_multicore_runner.ml. This ensures that order updates and cancellations are executed immediately on
  incoming book ticks.

  Third, simple bots often cancel and replace their orders too frequently, losing their time-priority queue position on the exchange. By being pushed to the back of the queue, they only
  get executed when the market sweeps the entire level, which is almost always a toxic trade. Our strategy manages this by keeping resting orders intact unless the target quote price
  shifts beyond a minimum tick threshold.

  Fourth, static spreads fail in volatile regimes. Symmetrical quoting that does not adjust to real-time volatility gets overrun during high-volatility events. We mitigate this by scaling
  our half-width quotes dynamically using the running variance of log returns.

  Finally, failing to manage inventory close-out forces bots to execute aggressive liquidations at the market close, crossing wide spreads and giving back all day-session profits. Our
  implementation of the Almgren-Chriss optimal trajectory ensures that we monitor and adjust inventory throughout the final fifteen minutes of the day, avoiding panic liquidations at the
  final bell.

