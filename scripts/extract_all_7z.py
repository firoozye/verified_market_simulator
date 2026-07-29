import os
import sys
import glob
import time

try:
    import py7zr
except ImportError:
    print("Error: 'py7zr' is not installed in the active environment.")
    sys.exit(1)

def extract_archive(filepath):
    # Determine destination folder name (e.g. data/AAPL_archive)
    dest_dir = filepath.replace(".7z", "")
    
    if os.path.exists(dest_dir):
        print(f"Skipping {filepath} - extraction folder '{dest_dir}' already exists.")
        return
        
    print(f"\n[{time.strftime('%H:%M:%S')}] Extracting {filepath} to {dest_dir}...")
    os.makedirs(dest_dir, exist_ok=True)
    
    start_time = time.time()
    try:
        with py7zr.SevenZipFile(filepath, mode='r') as archive:
            archive.extractall(path=dest_dir)
        elapsed = time.time() - start_time
        print(f"Successfully extracted {filepath} in {elapsed:.1f} seconds.")
    except Exception as e:
        print(f"Error extracting {filepath}: {e}")
        # Clean up failed directory to allow retrying
        try:
            os.rmdir(dest_dir)
        except:
            pass

def main():
    # Find all .7z files in the data/ directory
    archives = glob.glob("data/*.7z")
    if not archives:
        print("No .7z archive files found in data/ directory.")
        return
        
    # Sort to run in predictable order
    archives.sort()
    
    print(f"Found {len(archives)} archives in data/ to process.")
    for archive in archives:
        # Skip small test files or metadata if any
        if os.path.getsize(archive) < 100_000:
            print(f"Skipping tiny metadata/test file: {archive}")
            continue
        extract_archive(archive)
        
    print("\nAll extractions complete.")

if __name__ == "__main__":
    main()
