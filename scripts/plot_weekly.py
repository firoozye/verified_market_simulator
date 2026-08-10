#!/usr/bin/env python3
import os
import sys
import pandas as pd
import matplotlib.pyplot as plt

def plot_weekly(csv_paths, output_image_path):
    print(f"Reading {len(csv_paths)} files for weekly concatenation...")
    
    weekly_dfs = []
    weekly_prices = []
    weekly_volumes = []
    
    cumulative_pnl = 0.0
    cumulative_slippage = 0.0
    
    # Standard trading session length is 6.5 hours (09:30 to 16:00)
    day_length_hours = 6.5
    
    for idx, path in enumerate(csv_paths):
        if not os.path.exists(path):
            print(f"Warning: File not found at {path}, skipping.")
            continue
            
        df = pd.read_csv(path)
        df = df[df['time_ns'] > 0].copy()
        if df.empty:
            continue
            
        start_time = df['time_ns'].iloc[0]
        
        # Calculate continuous time timeline
        df['elapsed_hours'] = (df['time_ns'] - start_time) / 1e9 / 3600.0 + (idx * day_length_hours)
        
        # Accumulate PnL and Slippage continuously across days
        df['pnl_mtm'] = df['pnl'] + cumulative_pnl
        df['slippage_acc'] = df['slippage'] + cumulative_slippage
        
        cumulative_pnl = df['pnl_mtm'].iloc[-1]
        cumulative_slippage = df['slippage_acc'].iloc[-1]
        
        # Extract price data for this day
        price_df = df[(df['best_bid'] > 0) & (df['best_ask'] > 0)].copy()
        if not price_df.empty:
            price_df['mid_price'] = (price_df['best_bid'] + price_df['best_ask']) / 2.0 / 10000.0
            price_df['bid_usd'] = price_df['best_bid'] / 10000.0
            price_df['ask_usd'] = price_df['best_ask'] / 10000.0
            weekly_prices.append(price_df)
            
        # Calculate volume per minute for this day
        fills = df[df['event_type'] == 'FILL'].copy()
        if not fills.empty:
            fills['datetime'] = pd.to_datetime(fills['time_ns'], unit='ns')
            vol_series = fills.set_index('datetime')['size'].resample('1Min').sum().fillna(0)
            start_dt = pd.to_datetime(start_time, unit='ns')
            vol_elapsed = (vol_series.index - start_dt).total_seconds() / 3600.0 + (idx * day_length_hours)
            smoothed_vol = vol_series.rolling(window=10, min_periods=1, center=True).mean()
            vol_df = pd.DataFrame({
                'elapsed_hours': vol_elapsed,
                'smoothed_volume': smoothed_vol
            })
            weekly_volumes.append(vol_df)
            
        weekly_dfs.append(df)
        
    if not weekly_dfs:
        print("Error: No valid data found to plot.")
        sys.exit(1)
        
    full_df = pd.concat(weekly_dfs)
    full_price_df = pd.concat(weekly_prices) if weekly_prices else pd.DataFrame()
    full_vol_df = pd.concat(weekly_volumes) if weekly_volumes else pd.DataFrame()
    
    # Plotting layout (3x2 grid)
    fig, axs = plt.subplots(3, 2, figsize=(18, 14))
    fig.suptitle("Weekly Multi-Day Backtest Summary Dashboard (5-Day Continuous)", fontsize=16, fontweight='bold')
    
    # 1. MTM PnL (Continuous)
    axs[0, 0].plot(full_df['elapsed_hours'], full_df['pnl_mtm'], color='#1f77b4', linewidth=1.5, label='Mark-to-Market PnL')
    axs[0, 0].set_title('Accumulated Weekly MTM PnL (USD)', fontsize=12, fontweight='semibold')
    axs[0, 0].set_ylabel('PnL (USD)', fontsize=10)
    axs[0, 0].grid(True, linestyle='--', alpha=0.5)
    
    # Add vertical lines separating trading days
    for idx in range(1, len(csv_paths)):
        axs[0, 0].axvline(x=idx * day_length_hours, color='gray', linestyle=':', alpha=0.7)
    axs[0, 0].legend(loc='upper left')
    
    # 2. Inventory position
    axs[0, 1].plot(full_df['elapsed_hours'], full_df['position'], color='#ff7f0e', linewidth=1.2, label='Position')
    axs[0, 1].axhline(y=0, color='black', linestyle='-', linewidth=0.8)
    axs[0, 1].axhline(y=700, color='red', linestyle='--', linewidth=0.8, alpha=0.5, label='70% Limit (700)')
    axs[0, 1].axhline(y=-700, color='red', linestyle='--', linewidth=0.8, alpha=0.5)
    axs[0, 1].set_title('Intraday Inventory Position (Shares)', fontsize=12, fontweight='semibold')
    axs[0, 1].set_ylabel('Shares', fontsize=10)
    axs[0, 1].grid(True, linestyle='--', alpha=0.5)
    for idx in range(1, len(csv_paths)):
        axs[0, 1].axvline(x=idx * day_length_hours, color='gray', linestyle=':', alpha=0.7)
    axs[0, 1].legend(loc='upper left')
    
    # 3. Slippage
    axs[1, 0].plot(full_df['elapsed_hours'], full_df['slippage_acc'], color='#d62728', linewidth=1.5, label='Slippage')
    axs[1, 0].set_title('Accumulated Weekly Execution Slippage (Ticks)', fontsize=12, fontweight='semibold')
    axs[1, 0].set_ylabel('Slippage (Ticks)', fontsize=10)
    axs[1, 0].grid(True, linestyle='--', alpha=0.5)
    for idx in range(1, len(csv_paths)):
        axs[1, 0].axvline(x=idx * day_length_hours, color='gray', linestyle=':', alpha=0.7)
    axs[1, 0].legend(loc='upper left')
    
    # 4. Market Price Envelope
    if not full_price_df.empty:
        axs[1, 1].plot(full_price_df['elapsed_hours'], full_price_df['mid_price'], color='#2ca02c', linewidth=1.5, label='Market Mid')
        axs[1, 1].plot(full_price_df['elapsed_hours'], full_price_df['bid_usd'], color='#1f77b4', linewidth=0.8, linestyle=':', alpha=0.5, label='Best Bid')
        axs[1, 1].plot(full_price_df['elapsed_hours'], full_price_df['ask_usd'], color='#d62728', linewidth=0.8, linestyle=':', alpha=0.5, label='Best Ask')
        # Dynamic Y-lim close to the week's trading range
        axs[1, 1].set_ylim(255.0, 270.0)
    axs[1, 1].set_title('Market Price Envelope (USD) [Focused]', fontsize=12, fontweight='semibold')
    axs[1, 1].set_ylabel('Price (USD)', fontsize=10)
    axs[1, 1].grid(True, linestyle='--', alpha=0.5)
    for idx in range(1, len(csv_paths)):
        axs[1, 1].axvline(x=idx * day_length_hours, color='gray', linestyle=':', alpha=0.7)
    axs[1, 1].legend(loc='upper left')
    
    # 5. Volume over time
    if not full_vol_df.empty:
        axs[2, 0].plot(full_vol_df['elapsed_hours'], full_vol_df['smoothed_volume'], color='#9467bd', linewidth=1.5, label='10-Min SMA Volume')
    axs[2, 0].set_title('Smoothed Trade Execution Volume (Shares / Min)', fontsize=12, fontweight='semibold')
    axs[2, 0].set_xlabel('Total Elapsed Time (Hours)', fontsize=10)
    axs[2, 0].set_ylabel('Volume (Shares/Min)', fontsize=10)
    axs[2, 0].grid(True, linestyle='--', alpha=0.5)
    for idx in range(1, len(csv_paths)):
        axs[2, 0].axvline(x=idx * day_length_hours, color='gray', linestyle=':', alpha=0.7)
    axs[2, 0].legend(loc='upper left')
    
    # Hide the 6th panel
    axs[2, 1].axis('off')
    
    plt.tight_layout(rect=[0, 0.03, 1, 0.95])
    
    out_dir = os.path.dirname(output_image_path)
    if out_dir and not os.path.exists(out_dir):
        os.makedirs(out_dir, exist_ok=True)
        
    plt.savefig(output_image_path, dpi=300)
    print(f"Successfully saved weekly analysis dashboard to {output_image_path}")

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python scripts/plot_weekly.py <csv_1> <csv_2> ... <output_image_path>")
        sys.exit(1)
        
    csv_inputs = sys.argv[1:-1]
    image_out = sys.argv[-1]
    plot_weekly(csv_inputs, image_out)
