import os
import subprocess
import json
import shutil

def test_parallel_backtest_system():
    # Setup paths
    input_file = "data/aapl_output.bin"
    output_dir = "data/test_output"
    
    # Clean output directory
    if os.path.exists(output_dir):
        shutil.rmtree(output_dir)
        
    # Run the OCaml coordinator
    cmd = [
        "opam", "exec", "--", "dune", "exec", "coordinator", "--",
        "-input", input_file,
        "-strides", "3",
        "-workers", "2",
        "-warmup", "300",
        "-output-dir", output_dir,
        "-strategy", "python3 scripts/bar_ewma_mean_reversion.py"
    ]
    
    print(f"Running command: {' '.join(cmd)}")
    result = subprocess.run(cmd, capture_output=True, text=True)
    
    # Assert execution completed successfully
    assert result.returncode == 0, f"Coordinator failed with output:\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}"
    
    # Verify outputs exist
    for i in range(1, 4):
        json_path = os.path.join(output_dir, f"stride_{i}.json")
        log_path = os.path.join(output_dir, f"stride_{i}.log")
        
        assert os.path.exists(json_path), f"Output JSON {json_path} does not exist"
        assert os.path.exists(log_path), f"Output log {log_path} does not exist"
        
        # Verify JSON content
        with open(json_path, 'r') as f:
            data = json.load(f)
            
        assert data["stride_index"] == i
        assert "organic_realized_pnl" in data
        assert "synthetic_close_out_pnl" in data
        assert "total_pnl" in data
        assert "total_slippage" in data
        assert "final_position" in data
        assert "final_mid_price" in data
        
    print("Test passed! Parallel coordinator ran and outputs aggregated successfully.")

if __name__ == "__main__":
    test_parallel_backtest_system()
