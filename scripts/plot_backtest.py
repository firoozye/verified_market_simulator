#!/usr/bin/env python3
import os
import sys
import pandas as pd
import matplotlib.pyplot as plt

def plot_backtest(csv_path, output_image_path):
    if not os.path.exists(csv_path):
        print(f"Error: CSV file not found at {csv_path}")
        sys.exit(1)

    print(f"Reading backtest telemetry from {csv_path}...")
    df = pd.read_csv(csv_path)

    # Filter out initial state rows if they contain invalid timestamps
    df = df[df['time_ns'] > 0].copy()

    if df.empty:
        print("Error: No valid simulation rows found in CSV.")
        sys.exit(1)

    # Convert timestamps from nanoseconds to elapsed hours
    start_time = df['time_ns'].iloc[0]
    df['elapsed_hours'] = (df['time_ns'] - start_time) / 1e9 / 3600.0

    # Filter out unpopulated book states for clean price scaling
    price_df = df[(df['best_bid'] > 0) & (df['best_ask'] > 0)].copy()
    price_df['mid_price'] = (price_df['best_bid'] + price_df['best_ask']) / 2.0 / 10000.0

    # Set up the plotting grid (3x2)
    fig, axs = plt.subplots(3, 2, figsize=(16, 12), sharex=True)
    fig.suptitle(f"Backtest Analysis Summary: {os.path.basename(csv_path)}", fontsize=16, fontweight='bold')

    # Panel 1: Mark-to-Market PnL
    axs[0, 0].plot(df['elapsed_hours'], df['pnl'], color='#1f77b4', linewidth=1.5, label='Mark-to-Market PnL')
    axs[0, 0].set_title('Mark-to-Market PnL (USD) Over Time', fontsize=12, fontweight='semibold')
    axs[0, 0].set_ylabel('PnL (USD)', fontsize=10)
    axs[0, 0].grid(True, linestyle='--', alpha=0.5)
    axs[0, 0].legend(loc='upper left')

    # Panel 2: Inventory / Position
    axs[0, 1].plot(df['elapsed_hours'], df['position'], color='#ff7f0e', linewidth=1.5, label='Position')
    axs[0, 1].axhline(y=0, color='black', linestyle='-', linewidth=0.8)
    axs[0, 1].axhline(y=700, color='red', linestyle='--', linewidth=0.8, alpha=0.7, label='70% Skew Limit (700)')
    axs[0, 1].axhline(y=-700, color='red', linestyle='--', linewidth=0.8, alpha=0.7)
    axs[0, 1].axhline(y=1000, color='darkred', linestyle=':', linewidth=0.8, alpha=0.7, label='Hard Limit (1000)')
    axs[0, 1].axhline(y=-1000, color='darkred', linestyle=':', linewidth=0.8, alpha=0.7)
    axs[0, 1].set_title('Inventory Position (Shares)', fontsize=12, fontweight='semibold')
    axs[0, 1].set_ylabel('Shares', fontsize=10)
    axs[0, 1].grid(True, linestyle='--', alpha=0.5)
    axs[0, 1].legend(loc='upper left')

    # Panel 3: Execution Slippage
    axs[1, 0].plot(df['elapsed_hours'], df['slippage'], color='#d62728', linewidth=1.5, label='Slippage')
    axs[1, 0].set_title('Accumulated Execution Slippage (Ticks)', fontsize=12, fontweight='semibold')
    axs[1, 0].set_ylabel('Slippage (Ticks)', fontsize=10)
    axs[1, 0].grid(True, linestyle='--', alpha=0.5)
    axs[1, 0].legend(loc='upper left')

    # Panel 4: Market Mid Price (Zoomed to 260 - 265 USD) with Best Bid and Best Ask
    price_df['bid_usd'] = price_df['best_bid'] / 10000.0
    price_df['ask_usd'] = price_df['best_ask'] / 10000.0
    axs[1, 1].plot(price_df['elapsed_hours'], price_df['mid_price'], color='#2ca02c', linewidth=1.5, label='Market Mid')
    axs[1, 1].plot(price_df['elapsed_hours'], price_df['bid_usd'], color='#1f77b4', linewidth=1.0, linestyle=':', alpha=0.7, label='Best Bid')
    axs[1, 1].plot(price_df['elapsed_hours'], price_df['ask_usd'], color='#d62728', linewidth=1.0, linestyle=':', alpha=0.7, label='Best Ask')
    axs[1, 1].set_ylim(260.0, 265.0)
    axs[1, 1].set_title('Market Price Envelope (USD) [Zoomed]', fontsize=12, fontweight='semibold')
    axs[1, 1].set_ylabel('Price (USD)', fontsize=10)
    axs[1, 1].grid(True, linestyle='--', alpha=0.5)
    axs[1, 1].legend(loc='upper left')

    # Panel 5: Smoothed Trade Volume Over Time
    fills = df[df['event_type'] == 'FILL'].copy()
    if not fills.empty:
        fills['datetime'] = pd.to_datetime(fills['time_ns'], unit='ns')
        vol_series = fills.set_index('datetime')['size'].resample('1Min').sum().fillna(0)
        start_dt = pd.to_datetime(start_time, unit='ns')
        vol_elapsed = (vol_series.index - start_dt).total_seconds() / 3600.0
        smoothed_vol = vol_series.rolling(window=10, min_periods=1, center=True).mean()
        axs[2, 0].plot(vol_elapsed, smoothed_vol, color='#9467bd', linewidth=1.5, label='10-Min SMA Volume')
    else:
        axs[2, 0].plot([], [], color='#9467bd', linewidth=1.5, label='Volume')
    axs[2, 0].set_title('Smoothed Trade Execution Volume (Shares / Min)', fontsize=12, fontweight='semibold')
    axs[2, 0].set_xlabel('Elapsed Time (Hours)', fontsize=10)
    axs[2, 0].set_ylabel('Volume (Shares/Min)', fontsize=10)
    axs[2, 0].grid(True, linestyle='--', alpha=0.5)
    axs[2, 0].legend(loc='upper left')

    # Panel 6: Unused / Hidden
    axs[2, 1].axis('off')

    plt.tight_layout(rect=[0, 0.03, 1, 0.95])
    
    # Ensure directory exists for the output image
    out_dir = os.path.dirname(output_image_path)
    if out_dir and not os.path.exists(out_dir):
        os.makedirs(out_dir, exist_ok=True)

    plt.savefig(output_image_path, dpi=300)
    print(f"Successfully saved analysis chart to {output_image_path}")

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python scripts/plot_backtest.py <input_csv_path> <output_image_path>")
        sys.exit(1)
    plot_backtest(sys.argv[1], sys.argv[2])
