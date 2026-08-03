import os
import shutil
import glob

def organize():
    base_dir = "data"
    if not os.path.exists(base_dir):
        print(f"Directory {base_dir} does not exist.")
        return

    # 1. Define target structures
    archives_dir = os.path.join(base_dir, "archives")
    logs_dir = os.path.join(base_dir, "logs")
    plots_dir = os.path.join(base_dir, "plots")

    os.makedirs(archives_dir, exist_ok=True)
    os.makedirs(logs_dir, exist_ok=True)
    os.makedirs(plots_dir, exist_ok=True)

    # 2. Tickers to organize
    tickers = ["AAPL", "GOOG", "META", "NVDA", "ORCL", "AMZN"]

    # 3. Move .tvms and ticker-specific CSV files into ticker subdirectories
    for ticker in tickers:
        ticker_dir = os.path.join(base_dir, ticker)
        os.makedirs(ticker_dir, exist_ok=True)

        # Move daily tvms files (e.g., AAPL_2026-03-02.tvms)
        for tvms_file in glob.glob(os.path.join(base_dir, f"{ticker}_*.tvms")):
            shutil.move(tvms_file, os.path.join(ticker_dir, os.path.basename(tvms_file)))

        # Move ticker-specific raw csv files (e.g., AMZN_2012-06-21_*.csv)
        for csv_file in glob.glob(os.path.join(base_dir, f"{ticker}_*.csv")):
            shutil.move(csv_file, os.path.join(ticker_dir, os.path.basename(csv_file)))

        # Move ticker archives and archive directories
        archive_7z = os.path.join(base_dir, f"{ticker}_archive.7z")
        if os.path.exists(archive_7z):
            shutil.move(archive_7z, os.path.join(archives_dir, os.path.basename(archive_7z)))

        archive_folder = os.path.join(base_dir, f"{ticker}_archive")
        if os.path.exists(archive_folder):
            shutil.move(archive_folder, os.path.join(archives_dir, os.path.basename(archive_folder)))

    # 4. Move generic output plots
    for png in glob.glob(os.path.join(base_dir, "*.png")):
        shutil.move(png, os.path.join(plots_dir, os.path.basename(png)))

    # 5. Move generic logs and backtest output logs
    log_files = ["bar_logs.csv", "trades_log.csv", "drift_report.csv"]
    for log in log_files:
        path = os.path.join(base_dir, log)
        if os.path.exists(path):
            shutil.move(path, os.path.join(logs_dir, log))

    # Move any stray .bin or test output files to logs/temp
    temp_dir = os.path.join(logs_dir, "temp")
    os.makedirs(temp_dir, exist_ok=True)
    for bin_file in glob.glob(os.path.join(base_dir, "*.bin")):
        shutil.move(bin_file, os.path.join(temp_dir, os.path.basename(bin_file)))

    print("Data directory successfully organized!")

if __name__ == "__main__":
    organize()
