import os
import sys
import glob
import time
import subprocess
import shutil

def clean_failed_directory(dest_dir):
    # If the directory exists but was a failed/incomplete extraction, remove it
    if os.path.exists(dest_dir):
        # We consider it failed if it contains zero-byte files (typical of OOM crashes)
        has_empty_files = False
        for root, dirs, files in os.walk(dest_dir):
            for file in files:
                if os.path.getsize(os.path.join(root, file)) == 0:
                    has_empty_files = True
                    break
            if has_empty_files:
                break
                
        if has_empty_files:
            print(f"Detected incomplete/failed previous extraction in {dest_dir}. Cleaning up...")
            shutil.rmtree(dest_dir)

def extract_archive(filepath):
    dest_dir = filepath.replace(".7z", "")
    
    # Check and clean up any failed attempts
    clean_failed_directory(dest_dir)
    
    if os.path.exists(dest_dir):
        print(f"Skipping {filepath} - extraction folder '{dest_dir}' already exists.")
        return
        
    print(f"\n[{time.strftime('%H:%M:%S')}] Extracting {filepath} to {dest_dir} using 7za...")
    
    start_time = time.time()
    try:
        # Run native 7za command (extremely memory-efficient and fast)
        result = subprocess.run(
            ["7za", "x", filepath, f"-o{dest_dir}", "-y"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True
        )
        
        if result.returncode == 0:
            elapsed = time.time() - start_time
            print(f"Successfully extracted {filepath} in {elapsed:.1f} seconds.")
        else:
            print(f"Error extracting {filepath} (7za exit code {result.returncode}):")
            print(result.stderr)
    except Exception as e:
        print(f"Error running 7za subprocess: {e}")

def main():
    archives = glob.glob("data/*.7z")
    if not archives:
        print("No .7z archive files found in data/ directory.")
        return
        
    archives.sort()
    
    print(f"Found {len(archives)} archives in data/ to process.")
    for archive in archives:
        if os.path.getsize(archive) < 100_000:
            print(f"Skipping tiny metadata/test file: {archive}")
            continue
        extract_archive(archive)
        
    print("\nAll extractions complete.")

if __name__ == "__main__":
    main()
