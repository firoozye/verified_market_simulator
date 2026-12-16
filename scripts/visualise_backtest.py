import os
import subprocess
import pandas as pd
import numpy as np
import matplotlib.pyplot as plt
import argparse

def run_backtest(mode="high", latency_us=5, bar_sec=20, half_life_min=3.0):
    print(f"Running backtest with strategy in {mode}-alloc mode, {latency_us} us latency, bar_sec={bar_sec}s, half_life={half_life_min}m...")
    
    # Run the single stride backtest via the OCaml coordinator
    cmd = [
        "opam", "exec", "--", "dune", "exec", "coordinator", "--",
        "-input", "data/aapl_output.bin",
        "-strides", "1",
        "-workers", "1",
        "-warmup", "3600",
        "-output-dir", "data/output",
        "-latency-us", str(latency_us),
        "-strategy", f"python3 scripts/bar_ewma_mean_reversion.py {mode} --bar-sec {bar_sec} --half-life-min {half_life_min}"
    ]
    
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        print(f"Error executing backtest:\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}")
        return False
    return True

def calculate_metrics(df, initial_capital=100_000.0, bar_sec=20):
    # mtm_pnl is in LOBSTER scaling (10,000 = 1 USD)
    df['mtm_usd'] = df['mtm_pnl'] / 10000.0
    df['realized_usd'] = df['realized_pnl'] / 10000.0
    df['portfolio_value'] = initial_capital + df['mtm_usd']
    
    # absolute returns in USD
    df['returns_usd'] = df['mtm_usd'].diff().fillna(0)
    
    # percentage returns
    df['pct_returns'] = df['portfolio_value'].pct_change().fillna(0)
    
    # Annualisation factor: 252 days/year * 6.5 hours/day * (3600 / bar_sec) bars/hour
    ann_factor = 252 * 6.5 * (3600.0 / bar_sec)
    
    # Annualised Return
    mean_return_usd = df['returns_usd'].mean()
    ann_return_usd = mean_return_usd * ann_factor
    ann_return_pct = df['pct_returns'].mean() * ann_factor
    
    # Annualised Volatility
    vol_pct = df['pct_returns'].std() * np.sqrt(ann_factor)
    
    # Sharpe Ratio (assuming risk free rate = 0)
    sharpe = 0.0
    if vol_pct > 0:
        sharpe = ann_return_pct / vol_pct
        
    # Sortino Ratio (downside volatility)
    downside_returns = df['pct_returns'][df['pct_returns'] < 0]
    downside_vol = downside_returns.std() * np.sqrt(ann_factor)
    sortino = 0.0
    if downside_vol > 0:
        sortino = ann_return_pct / downside_vol
        
    # Drawdown calculation
    df['peak'] = df['portfolio_value'].cummax()
    df['drawdown'] = (df['peak'] - df['portfolio_value']) / df['peak']
    max_drawdown = df['drawdown'].max()
    
    # Calmar Ratio
    calmar = 0.0
    if max_drawdown > 0:
        calmar = ann_return_pct / max_drawdown
        
    return {
        "final_value": df['portfolio_value'].iloc[-1],
        "total_profit_usd": df['mtm_usd'].iloc[-1] - df['mtm_usd'].iloc[0],
        "ann_return_pct": ann_return_pct,
        "ann_vol_pct": vol_pct,
        "sharpe": sharpe,
        "sortino": sortino,
        "max_drawdown_pct": max_drawdown,
        "calmar": calmar
    }

def analyze_sub_periods(df, initial_capital=100_000.0, bar_sec=20):
    # Parse datetimes
    df['datetime'] = pd.to_datetime(df['time_ns'], unit='ns')
    df.set_index('datetime', inplace=True)
    
    # Calculate total duration in days
    total_days = (df.index.max() - df.index.min()).days
    
    slices = []
    
    # If total duration spans more than 30 days, we assume it's a multi-period backtest
    if total_days > 30:
        slices.append(("Full Period", df))
        
        # Slices by year
        years = df.index.year.unique()
        for yr in sorted(years):
            slices.append((f"Year {yr}", df[df.index.year == yr]))
            
        # Trailing 1 Year
        one_year_ago = df.index.max() - pd.DateOffset(years=1)
        if one_year_ago >= df.index.min():
            slices.append(("Trailing 1 Year", df[df.index >= one_year_ago]))
            
        # Trailing 6 Months
        six_months_ago = df.index.max() - pd.DateOffset(months=6)
        if six_months_ago >= df.index.min():
            slices.append(("Trailing 6 Months", df[df.index >= six_months_ago]))
    else:
        # For short/single-day tests, split by fraction of data
        n = len(df)
        slices.append(("Full Period", df))
        slices.append(("First Half", df.iloc[:n//2]))
        slices.append(("Second Half", df.iloc[n//2:]))
        slices.append(("Trailing 25%", df.iloc[int(n*0.75):]))
        
    print(f"\n==========================================================================================")
    print(f"                               SUB-PERIOD PERFORMANCE STATISTICS")
    print(f"==========================================================================================")
    print(f"%-20s %-14s %-12s %-12s %-8s %-8s %-10s" % 
          ("Period", "Net Profit USD", "Ann. Return", "Ann. Vol", "Sharpe", "Sortino", "Max DD"))
    print("-" * 92)
    
    for name, sub_df in slices:
        if len(sub_df) < 5:
            continue
            
        metrics = calculate_metrics(sub_df.copy(), initial_capital, bar_sec)
        print(f"%-20s %-+14.2f %-12.2f%% %-12.2f%% %-8.2f %-8.2f %-10.2f%%" % (
            name,
            metrics['total_profit_usd'],
            metrics['ann_return_pct'] * 100,
            metrics['ann_vol_pct'] * 100,
            metrics['sharpe'],
            metrics['sortino'],
            metrics['max_drawdown_pct'] * 100
        ))
    print(f"==========================================================================================\n")

def plot_performance(df, metrics, mode, trade_count=0, total_volume=0):
    df['time_min'] = np.arange(len(df))
    
    fig, axes = plt.subplots(3, 1, figsize=(12, 10), sharex=True)
    
    # 1. Price & EWMA Reference
    axes[0].plot(df['time_min'], df['mid_price'] / 10000.0, label='AAPL Mid Price', color='#4F46E5', alpha=0.7)
    axes[0].plot(df['time_min'], df['ewma'] / 10000.0, label='EWMA Ref', color='#EF4444', linestyle='--')
    axes[0].set_title('Asset Price vs. EWMA Signal Reference')
    axes[0].set_ylabel('Price (USD)')
    axes[0].legend()
    axes[0].grid(True, alpha=0.3)
    
    # 2. Actual MTM vs Mid-to-Mid PnL
    df['mid_diff'] = df['mid_price'].diff().fillna(0) / 10000.0
    df['mid_to_mid'] = (df['position'].shift(1).fillna(0) * df['mid_diff']).cumsum()
    
    axes[1].plot(df['time_min'], df['mid_to_mid'], label='Theoretical Mid-to-Mid PnL', color='#3B82F6', alpha=0.8)
    axes[1].plot(df['time_min'], df['mtm_usd'], label='Actual Total MTM PnL', color='#10B981', linewidth=2)
    axes[1].set_title('Cumulative Performance & Slippage Drag')
    axes[1].set_ylabel('PnL (USD)')
    axes[1].legend()
    axes[1].grid(True, alpha=0.3)
    
    # 3. Position Size & Drawdown
    color = '#F59E0B'
    axes[2].set_ylabel('Position (Shares)', color=color)
    axes[2].plot(df['time_min'], df['position'], label='Position', color=color, alpha=0.7)
    axes[2].tick_params(axis='y', labelcolor=color)
    
    ax2 = axes[2].twinx()
    color2 = '#EF4444'
    ax2.set_ylabel('Drawdown (%)', color=color2)
    ax2.fill_between(df['time_min'], 0, df['drawdown'] * 100, label='Drawdown', color=color2, alpha=0.2)
    ax2.tick_params(axis='y', labelcolor=color2)
    
    axes[2].set_title('Strategy Exposure & Peak-to-Trough Drawdowns')
    axes[2].set_xlabel('Simulation Time (Minutes)')
    axes[2].grid(True, alpha=0.3)
    
    plt.tight_layout()
    chart_path = f"data/backtest_{mode}_chart.png"
    plt.savefig(chart_path, dpi=300)
    print(f"Performance chart saved to: {chart_path}")
    
    # Print metrics table
    print(f"\n==================================================")
    print(f"      PERFORMANCE METRICS SUMMARY ({mode.upper()}-ALLOC)")
    print(f"==================================================")
    print(f"Final Portfolio Value:   ${metrics['final_value']:,.2f}")
    print(f"Total Profit/Loss:       ${metrics['total_profit_usd']:+,.2f}")
    print(f"Annualized Return:       {metrics['ann_return_pct'] * 100:.2f}%")
    print(f"Annualized Volatility:   {metrics['ann_vol_pct'] * 100:.2f}%")
    print(f"Sharpe Ratio (ann.):     {metrics['sharpe']:.2f}")
    print(f"Sortino Ratio (ann.):    {metrics['sortino']:.2f}")
    print(f"Max Drawdown:            {metrics['max_drawdown_pct'] * 100:.2f}%")
    print(f"Calmar Ratio:            {metrics['calmar']:.2f}")
    print(f"Total Trades Executed:   {trade_count:,}")
    print(f"Total Traded Volume:     {total_volume:,} shares")
    print(f"==================================================\n")

def main():
    parser = argparse.ArgumentParser(description="Visualise Backtest Outputs")
    parser.add_argument("--mode", choices=["high", "low"], default="high", help="Strategy allocation mode")
    parser.add_argument("--latency-us", type=int, default=5, help="Simulation latency in microseconds")
    parser.add_argument("--bar-sec", type=int, default=20, help="Bar size in seconds")
    parser.add_argument("--half-life-min", type=float, default=3.0, help="EWMA half-life in minutes")
    args = parser.parse_args()
    
    if run_backtest(args.mode, args.latency_us, args.bar_sec, args.half_life_min):
        csv_path = "data/bar_logs.csv"
        if not os.path.exists(csv_path):
            print("Error: bar_logs.csv was not generated by the strategy.")
            return
            
        df = pd.read_csv(csv_path)
        if len(df) < 2:
            print("Error: Insufficient data in bar_logs.csv to compute performance metrics.")
            return
            
        trades_path = "data/trades_log.csv"
        trade_count = 0
        total_volume = 0
        if os.path.exists(trades_path):
            try:
                trades_df = pd.read_csv(trades_path)
                trade_count = len(trades_df)
                total_volume = trades_df['size'].sum()
            except Exception as e:
                print(f"Warning: could not parse trades log: {e}")
                
        metrics = calculate_metrics(df, bar_sec=args.bar_sec)
        plot_performance(df, metrics, args.mode, trade_count, total_volume)
        analyze_sub_periods(df, bar_sec=args.bar_sec)

if __name__ == "__main__":
    main()
