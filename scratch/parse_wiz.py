import json
import re
import sys

try:
    with open('/home/firoozye/.gemini/antigravity-cli/brain/71b55f1f-3ccd-4f84-867b-0e0831958934/.system_generated/steps/4235/content.md', 'r') as f:
        html = f.read()
except Exception as e:
    print(f"Error opening file: {e}")
    sys.exit(1)

# Search for WIZ_global_data JSON
match = re.search(r'window\.WIZ_global_data\s*=\s*(\{.*?\});', html)
if match:
    try:
        data = json.loads(match.group(1))
        print("Successfully loaded WIZ_global_data JSON!")
        print("Keys:", list(data.keys()))
        
        # Search all values for keywords
        found = False
        for k, v in data.items():
            val_str = str(v)
            if any(term in val_str for term in ['OCaml', 'verification', 'Knight', 'simulator', 'preso', 'lecture']):
                print(f"\n=== Found keywords in key: {k} ===")
                print(val_str[:500] + "...")
                # Write full value to a scratch file
                with open('/home/firoozye/cluster_storage_active/dev/verified_market_simulator/scratch/wiz_match.json', 'w') as out:
                    json.dump(v, out, indent=2)
                found = True
        if not found:
            print("No matching keys found containing our keywords.")
    except Exception as e:
        print(f"Error decoding JSON: {e}")
else:
    print("Could not find window.WIZ_global_data pattern in HTML.")
