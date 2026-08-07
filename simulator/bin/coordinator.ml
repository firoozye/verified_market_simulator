open Yojson.Safe.Util

type stride_result = {
  stride_idx : int;
  organic_realized_pnl : int;
  synthetic_close_out_pnl : int;
  total_pnl : int;
  total_slippage : int;
  final_position : int;
  final_mid_price : int;
}

let parse_stride_json path =
  try
    let json = Yojson.Safe.from_file path in
    Some {
      stride_idx = member "stride_index" json |> to_int;
      organic_realized_pnl = member "organic_realized_pnl" json |> to_int;
      synthetic_close_out_pnl = member "synthetic_close_out_pnl" json |> to_int;
      total_pnl = member "total_pnl" json |> to_int;
      total_slippage = member "total_slippage" json |> to_int;
      final_position = member "final_position" json |> to_int;
      final_mid_price = member "final_mid_price" json |> to_int;
    }
  with _ -> None

let aggregate_results output_dir count =
  Printf.printf "\n=== Stride Performance Aggregation ===\n";
  Printf.printf "%-8s %-16s %-16s %-16s %-16s %-10s %-10s\n" 
    "Stride" "Organic PnL" "Synthetic PnL" "Total PnL" "Slippage" "Position" "Mid Price";
  Printf.printf "%s\n" (String.make 99 '-');
  
  let total_organic = ref 0 in
  let total_synthetic = ref 0 in
  let grand_total = ref 0 in
  let grand_slippage = ref 0 in
  
  for i = 1 to count do
    let path = Filename.concat output_dir (Printf.sprintf "stride_%d.json" i) in
    match parse_stride_json path with
    | None ->
        Printf.printf "%-8d [MISSING OR INCOMPLETE RESULT FILE]\n" i
    | Some r ->
        total_organic := !total_organic + r.organic_realized_pnl;
        total_synthetic := !total_synthetic + r.synthetic_close_out_pnl;
        grand_total := !grand_total + r.total_pnl;
        grand_slippage := !grand_slippage + r.total_slippage;
        Printf.printf "%-8d %-16.2f %-16.2f %-16.2f %-16.2f %-10d %-10.2f\n"
          r.stride_idx
          (float_of_int r.organic_realized_pnl /. 10000.0)
          (float_of_int r.synthetic_close_out_pnl /. 10000.0)
          (float_of_int r.total_pnl /. 10000.0)
          (float_of_int r.total_slippage /. 10000.0)
          r.final_position
          (float_of_int r.final_mid_price /. 10000.0)
  done;
  Printf.printf "%s\n" (String.make 99 '=');
  Printf.printf "%-8s %-16.2f %-16.2f %-16.2f %-16.2f\n\n"
    "TOTALS"
    (float_of_int !total_organic /. 10000.0)
    (float_of_int !total_synthetic /. 10000.0)
    (float_of_int !grand_total /. 10000.0)
    (float_of_int !grand_slippage /. 10000.0)

let run_local input strides workers warmup strategy_opt output_dir latency =
  Printf.printf "Starting local execution pool: %d strides across %d workers with %d us latency\n" strides workers latency;
  let next_stride = ref 1 in
  let active_pids = ref [] in
  
  if not (Sys.file_exists output_dir) then Unix.mkdir output_dir 0o755;
  
  let rec spawn_workers () =
    if List.length !active_pids < workers && !next_stride <= strides then begin
      let i = !next_stride in
      incr next_stride;
      let out_json = Filename.concat output_dir (Printf.sprintf "stride_%d.json" i) in
      let log_file = Filename.concat output_dir (Printf.sprintf "stride_%d.log" i) in
      
      let base_args = [|
        "main.exe";
        input;
        "-stride-index"; string_of_int i;
        "-stride-count"; string_of_int strides;
        "-warmup-seconds"; string_of_int warmup;
        "-stride-out"; out_json;
        "-latency-us"; string_of_int latency
      |] in
      
      let args = match strategy_opt with
        | None -> base_args
        | Some cmd -> Array.append base_args [| "-strategy"; cmd |]
      in
      
      let log_fd = Unix.openfile log_file [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o644 in
      let pid = Unix.create_process "_build/default/simulator/bin/main.exe" args Unix.stdin log_fd log_fd in
      Unix.close log_fd;
      active_pids := (pid, i) :: !active_pids;
      Printf.printf "Launched stride %d (PID: %d)\n%!" i pid;
      spawn_workers ()
    end
  in
  
  spawn_workers ();
  
  while !active_pids <> [] do
    let pid, status = Unix.wait () in
    match List.partition (fun (p, _) -> p = pid) !active_pids with
    | [(_, idx)], remaining ->
        active_pids := remaining;
        (match status with
         | Unix.WEXITED 0 ->
             Printf.printf "Stride %d finished successfully.\n%!" idx
         | _ ->
             Printf.printf "ERROR: Stride %d failed.\n%!" idx);
         spawn_workers ()
    | _ -> ()
  done;
  Printf.printf "All parallel strides completed.\n";
  aggregate_results output_dir strides

let generate_hpc_script input strides warmup strategy_opt output_dir latency =
  let wd = Sys.getcwd () in
  let script_content = Printf.sprintf {|#!/bin/bash
# SGE submission script for UCL CS HPC Cluster (using qsub task array)
#$ -N backtest_strides
#$ -o %s/stride_$TASK_ID.log
#$ -e %s/stride_$TASK_ID.err
#$ -l h_rt=04:00:00
#$ -l tmem=16G
#$ -l h_vmem=16G
#$ -R y
#$ -S /bin/bash
#$ -wd %s

# Run OCaml simulator stride
_build/default/simulator/bin/main.exe %s \
  -stride-index $SGE_TASK_ID \
  -stride-count %d \
  -warmup-seconds %d \
  -stride-out %s/stride_$SGE_TASK_ID.json \
  -latency-us %d %s
|} 
  output_dir output_dir wd input strides warmup output_dir latency
  (match strategy_opt with Some cmd -> "-strategy \"" ^ cmd ^ "\"" | None -> "")
  in
  let script_path = "qsub_stride_array.sh" in
  let oc = open_out script_path in
  output_string oc script_content;
  close_out oc;
  Unix.chmod script_path 0o755;
  Printf.printf "\nGenerated HPC SGE submit script: %s\n" script_path;
  Printf.printf "To submit this backtest task array to the UCL cluster:\n";
  Printf.printf "  qsub -t 1-%d %s\n\n" strides script_path;
  Printf.printf "Once all tasks have finished running, aggregate the results using:\n";
  Printf.printf "  dune exec coordinator -- -aggregate -strides %d -output-dir %s\n\n" strides output_dir

(* Finds all .tvms files recursively under the given directory *)
let rec find_tvms_files dir =
  if not (Sys.is_directory dir) then [dir]
  else
    let files = Sys.readdir dir in
    Array.fold_left (fun acc f ->
      let path = Filename.concat dir f in
      if Sys.is_directory path then
        acc @ find_tvms_files path
      else if Filename.check_suffix f ".tvms" then
        path :: acc
      else acc
    ) [] files

(* Dynamic multi-ticker static worker pool broker with taskset core binding *)
let run_multi_ticker input_dir workers cores_per_worker latency =
  Printf.printf "=== Starting Multi-Ticker Static Worker Pool Broker ===\n";
  let files = find_tvms_files input_dir in
  let total_files = List.length files in
  Printf.printf "Found %d TVMS files to process.\n" total_files;
  Printf.printf "Worker Pool Size: %d workers | Cores per worker: %d | Latency: %d us\n%!" workers cores_per_worker latency;

  let file_queue = ref files in
  let active_workers = ref [] in (* List of (pid, worker_idx, file_path) *)
  
  let rec spawn_next worker_idx =
    match !file_queue with
    | [] -> ()
    | file :: rest ->
        file_queue := rest;
        let start_core = worker_idx * cores_per_worker in
        let end_core = start_core + cores_per_worker - 1 in
        let cores_str = Printf.sprintf "%d-%d" start_core end_core in
        
        let log_file = Filename.concat "data/logs" (Printf.sprintf "worker_pool_%s.log" (Filename.basename file |> Filename.chop_extension)) in
        let _ = if not (Sys.file_exists "data/logs") then Unix.mkdir "data/logs" 0o755 in
        
        let args = [|
          "taskset";
          "-c"; cores_str;
          "_build/default/simulator/bin/decoupled_multicore_runner.exe";
          file;
          "-latency-us"; string_of_int latency
        |] in
        
        let log_fd = Unix.openfile log_file [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o644 in
        let pid = Unix.create_process "taskset" args Unix.stdin log_fd log_fd in
        Unix.close log_fd;
        
        active_workers := (pid, worker_idx, file) :: !active_workers;
        Printf.printf "Worker %d (Cores: %s): Processing %s (PID: %d)\n%!" worker_idx cores_str (Filename.basename file) pid
  in

  (* Fill the worker pool initially *)
  for w = 0 to workers - 1 do
    spawn_next w
  done;

  (* Monitor process completion and recycle core-allocated workers *)
  while !active_workers <> [] do
    let pid, status = Unix.wait () in
    match List.partition (fun (p, _, _) -> p = pid) !active_workers with
    | [(p, idx, file)], remaining ->
        active_workers := remaining;
        (match status with
         | Unix.WEXITED 0 ->
             Printf.printf "Worker %d: Completed %s successfully.\n%!" idx (Filename.basename file)
         | _ ->
             Printf.printf "ERROR: Worker %d: Failed on %s.\n%!" idx (Filename.basename file));
        spawn_next idx
    | _ -> ()
  done;
  Printf.printf "=== Multi-Ticker Static Worker Pool Completed ===\n"

let () =
  let strides = ref 10 in
  let workers = ref 4 in
  let cores_per_worker = ref 4 in
  let input = ref "" in
  let warmup = ref 3600 in
  let strategy = ref None in
  let mode = ref "local" in
  let output_dir = ref "data/output" in
  let aggregate_only = ref false in
  let latency = ref 5 in
  let multi_ticker = ref false in
  
  let spec = [
    ("-strides", Arg.Set_int strides, "Number of strides to split data into");
    ("-workers", Arg.Set_int workers, "Max number of parallel local workers");
    ("-cores-per-worker", Arg.Set_int cores_per_worker, "Number of CPU cores allocated per worker process");
    ("-input", Arg.Set_string input, "Path to the input binary data file or directory (for multi-ticker)");
    ("-warmup", Arg.Set_int warmup, "Warmup duration in seconds");
    ("-strategy", Arg.String (fun s -> strategy := Some s), "Strategy execution command");
    ("-mode", Arg.Symbol (["local"; "hpc"], (fun s -> mode := s)), "Execution mode (local | hpc)");
    ("-output-dir", Arg.Set_string output_dir, "Directory for output stride JSON results");
    ("-aggregate", Arg.Set aggregate_only, "Only aggregate existing stride result files");
    ("-latency-us", Arg.Set_int latency, "Algorithm execution latency in microseconds");
    ("-multi-ticker", Arg.Set multi_ticker, "Enable multi-ticker static worker pool broker mode");
  ] in
  Arg.parse spec (fun _ -> ()) "OCaml Parallel Backtest Coordinator";
  
  if !multi_ticker then
    let input_path = if !input = "" then "data" else !input in
    run_multi_ticker input_path !workers !cores_per_worker !latency
  else if !aggregate_only then
    aggregate_results !output_dir !strides
  else if !mode = "hpc" then
    generate_hpc_script !input !strides !warmup !strategy !output_dir !latency
  else
    run_local !input !strides !workers !warmup !strategy !output_dir !latency
