open Models
open Simulator_lib

module Strategy = Mean_reversion_strategy.Make (Order_book.L3Book)

type backtest_result = {
  ticker : string;
  messages_processed : int;
  final_pnl : float;
  final_position : int;
  total_slippage : int;
  elapsed_time : float;
}

let get_mid_price book =
  let best_ask = match Market_book.PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
  let best_bid = match Market_book.PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
  if best_ask > 0 && best_bid > 0 then (best_ask + best_bid) / 2
  else if best_ask > 0 then best_ask
  else if best_bid > 0 then best_bid
  else 0

let run_backtest path latency_us =
  let ticker_name = Filename.basename path |> Filename.chop_extension in
  let start_wall = Unix.gettimeofday () in

  let scratch_buf = Bytes.create 8 in
  let read_int64_le buf offset =
    for i = 0 to 7 do
      Bytes.set scratch_buf i buf.{offset + i}
    done;
    Bytes.get_int64_le scratch_buf 0
  in
  let read_uint64_le buf offset = read_int64_le buf offset in
  let read_uint32_le buf offset =
    for i = 0 to 3 do
      Bytes.set scratch_buf i buf.{offset + i}
    done;
    Bytes.get_int32_le scratch_buf 0 |> Int32.to_int
  in
  let read_uint8 buf offset = Char.code buf.{offset} in
  let read_int8 buf offset =
    let b = Char.code buf.{offset} in
    if b > 127 then b - 256 else b
  in
  let int_of_int64_safe (v : int64) : int =
    let min_int_64 = Int64.of_int min_int in
    let max_int_64 = Int64.of_int max_int in
    if v < min_int_64 || v > max_int_64 then
      failwith "Value overflowed OCaml 63-bit native int"
    else
      Int64.to_int v
  in

  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let stats = Unix.fstat fd in
  let size = stats.Unix.st_size in
  let mapping = Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|] in
  let buf = Bigarray.array1_of_genarray mapping in

  let magic = String.init 4 (fun i -> buf.{i}) in
  if magic <> "TVMS" then failwith "Invalid magic bytes";

  let offset = ref 13 in
  let num_asks = read_uint32_le buf !offset in
  offset := !offset + 4;

  let rec read_initial_orders acc count dir off =
    if count = 0 then (acc, off)
    else
      let id = read_uint64_le buf off |> int_of_int64_safe in
      let sz = read_uint64_le buf (off + 8) |> int_of_int64_safe in
      let price = read_int64_le buf (off + 16) |> int_of_int64_safe in
      let msg = { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } in
      let new_acc = Market_book.process_initial_order acc msg in
      read_initial_orders new_acc (count - 1) dir (off + 24)
  in

  let (book_with_asks, new_offset) = read_initial_orders Market_book.empty num_asks Sell !offset in
  offset := new_offset;

  let num_bids = read_uint32_le buf !offset in
  offset := !offset + 4;

  let (book_with_bids, new_offset) = read_initial_orders book_with_asks num_bids Buy !offset in
  offset := new_offset;

  let count = ref 0 in
  let current_eb = ref { Execution_book.empty with market_book = book_with_bids } in
  let strategy_state = ref Strategy.default_state in
  let next_wakeup_time = ref 0 in
  let wakeup_interval = 1_000_000_000 in
  let latency_ns = latency_us * 1000 in
  let pending_actions = ref [] in
  let total_slippage = ref 0 in
  let interval_vol = ref 0.0 in

  let rec process_pending time_ns =
    match !pending_actions with
    | (t_exec, action) :: rest when t_exec <= time_ns ->
        let mid_before = get_mid_price !current_eb.market_book in
        let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
        current_eb := new_eb;
        List.iter (fun (report : Algo_book.executed_order_report) ->
          let side_sign = if action.direction = Buy then 1 else -1 in
          let slippage = side_sign * (report.price - mid_before) in
          total_slippage := !total_slippage + (slippage * report.filled_size)
        ) algo_fills;
        pending_actions := rest;
        process_pending time_ns
    | _ -> ()
  in

  while !offset + 34 <= size do
    let cur = !offset in
    let ev_type_int = read_uint8 buf cur in
    let dir_int = read_int8 buf (cur + 1) in
    let time_ns = read_uint64_le buf (cur + 2) |> int_of_int64_safe in
    let id = read_uint64_le buf (cur + 10) |> int_of_int64_safe in
    let sz = read_uint64_le buf (cur + 18) |> int_of_int64_safe in
    let price = read_int64_le buf (cur + 26) |> int_of_int64_safe in

    let ev_type = event_type_of_int ev_type_int in
    let direction = side_of_int dir_int in

    let msg = {
      event_type = ev_type;
      direction;
      time_ns;
      order = { id; size = sz; price }
    } in

    if ev_type = ExecuteVisible || ev_type = ExecuteHidden then
      interval_vol := !interval_vol +. float_of_int sz;

    process_pending time_ns;

    if !next_wakeup_time = 0 then next_wakeup_time := time_ns;

    if time_ns >= !next_wakeup_time then begin
      let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
      let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
      
      let (next_strat, actions) = Strategy.process
        Strategy.default_params
        !strategy_state
        !current_eb.market_book
        ~position:!current_eb.algo_book.position
        ~interval_vol:!interval_vol
        ~time_ns
      in
      strategy_state := next_strat;
      interval_vol := 0.0;

      List.iter (fun act ->
        let action_msg = match act with
          | Mm_utils.Submit (p, s, side) ->
              { event_type = Submit; direction = side; time_ns = 0; order = { id = 0; size = s; price = p } }
          | Mm_utils.Cancel oid ->
              { event_type = Cancel; direction = Buy; time_ns = 0; order = { id = oid; size = 0; price = 0 } }
          | Mm_utils.Modify (oid, s) ->
              { event_type = Submit; direction = Buy; time_ns = 0; order = { id = oid; size = s; price = 0 } }
        in
        let is_crossed =
          if time_ns >= 56_700_000_000_000 then false
          else match action_msg.event_type with
            | Submit ->
                (action_msg.direction = Buy && best_ask > 0 && action_msg.order.price >= best_ask) ||
                (action_msg.direction = Sell && best_bid > 0 && action_msg.order.price <= best_bid)
            | _ -> false
        in
        if not is_crossed then begin
          let t_exec = time_ns + latency_ns in
          pending_actions := List.sort (fun (t1, _) (t2, _) -> compare t1 t2) ((t_exec, action_msg) :: !pending_actions)
        end
      ) actions;

      next_wakeup_time := !next_wakeup_time + wakeup_interval;
      if !next_wakeup_time <= time_ns then next_wakeup_time := time_ns + wakeup_interval
    end;

    let mid_before = get_mid_price !current_eb.market_book in
    let (next_eb, market_fills) = Execution_book.process_new_market_message !current_eb msg in
    current_eb := next_eb;
    List.iter (fun (report : Algo_book.executed_order_report) ->
      let side_sign = if msg.direction = Buy then -1 else 1 in
      let slippage = side_sign * (report.price - mid_before) in
      total_slippage := !total_slippage + (slippage * report.filled_size)
    ) market_fills;

    incr count;
    offset := cur + 34
  done;

  let rec process_remaining_pending () =
    match !pending_actions with
    | (_, action) :: rest ->
        let mid_before = get_mid_price !current_eb.market_book in
        let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
        current_eb := new_eb;
        List.iter (fun (report : Algo_book.executed_order_report) ->
          let side_sign = if action.direction = Buy then 1 else -1 in
          let slippage = side_sign * (report.price - mid_before) in
          total_slippage := !total_slippage + (slippage * report.filled_size)
        ) algo_fills;
        pending_actions := rest;
        process_remaining_pending ()
    | _ -> ()
  in
  process_remaining_pending ();
  Unix.close fd;

  let final_mid = get_mid_price !current_eb.market_book in
  let pos_before = !current_eb.algo_book.position in
  let pnl_before = !current_eb.algo_book.pnl in
  let (final_pos, final_pnl) =
    if pos_before <> 0 then begin
      Printf.printf "[CLEANUP %s] Liquidating remaining %d shares at final mid-price %d\n%!" ticker_name pos_before final_mid;
      (0, pnl_before + (pos_before * final_mid))
    end else
      (pos_before, pnl_before)
  in

  let end_wall = Unix.gettimeofday () in
  {
    ticker = ticker_name;
    messages_processed = !count;
    final_pnl = float_of_int final_pnl /. 10000.0;
    final_position = final_pos;
    total_slippage = !total_slippage;
    elapsed_time = end_wall -. start_wall;
  }

let () =
  let argc = Array.length Sys.argv in
  if argc < 2 then
    Printf.printf "Usage: %s <tvms_file_1> <tvms_file_2> ... [-latency-us <us>]\n" Sys.argv.(0)
  else
    let paths = ref [] in
    let latency_us = ref 5 in
    let i = ref 1 in
    while !i < argc do
      if Sys.argv.(!i) = "-latency-us" && !i + 1 < argc then begin
        latency_us := int_of_string Sys.argv.(!i + 1);
        i := !i + 2
      end else begin
        paths := Sys.argv.(!i) :: !paths;
        incr i
      end
    done;
    let paths = List.rev !paths in
    
    Printf.printf "=== OCaml 5 Parallel Multi-Ticker Backtester ===\n";
    Printf.printf "Spawning %d CPU domains...\n%!" (List.length paths);
    
    let start_total = Unix.gettimeofday () in
    
    (* Spawn a separate OCaml 5 Domain for each ticker backtest run *)
    let domains = List.map (fun path ->
      Domain.spawn (fun () -> run_backtest path !latency_us)
    ) paths in
    
    (* Join and retrieve results *)
    let results = List.map Domain.join domains in
    
    let end_total = Unix.gettimeofday () in
    let total_elapsed = end_total -. start_total in
    
    Printf.printf "\n%-10s | %-12s | %-12s | %-10s | %-10s | %-10s\n" 
      "Ticker" "Messages" "PnL (USD)" "Position" "Slippage" "Time (s)";
    Printf.printf "%s\n" (String.make 75 '-');
    
    let total_msgs = ref 0 in
    let total_pnl = ref 0.0 in
    
    List.iter (fun r ->
      total_msgs := !total_msgs + r.messages_processed;
      total_pnl := !total_pnl +. r.final_pnl;
      Printf.printf "%-10s | %-12d | %-12.2f | %-10d | %-10d | %-10.2fs\n"
        r.ticker r.messages_processed r.final_pnl r.final_position r.total_slippage r.elapsed_time
    ) results;
    
    Printf.printf "%s\n" (String.make 75 '=');
    Printf.printf "%-10s | %-12d | %-12.2f | %-33.2fs\n" 
      "TOTAL" !total_msgs !total_pnl total_elapsed
