open Models
open Simulator_lib

module Strategy = Mean_reversion_strategy.Make (Order_book.L3Book)

type slow_input = {
  mid_price : float;
  interval_vol : float;
}

let get_mid_price book =
  let best_ask = match Market_book.PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
  let best_bid = match Market_book.PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
  if best_ask > 0 && best_bid > 0 then (best_ask + best_bid) / 2
  else if best_ask > 0 then best_ask
  else 0

let get_mtm_pnl eb =
  let cash = eb.Execution_book.algo_book.pnl in
  let pos = eb.Execution_book.algo_book.position in
  let mid = get_mid_price eb.Execution_book.market_book in
  float_of_int (cash + (pos * mid)) /. 10000.0

let run_backtest path latency_us csv_out_path_opt =
  let recorder = match csv_out_path_opt with
    | Some csv_path -> Some (Backtest_recorder.create csv_path)
    | None -> None
  in
  let start_wall = Unix.gettimeofday () in
  Affinity.pin_thread 4;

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

  (* Shared atomic mailboxes for lock-free communication between the two domains *)
  let initial_mid = get_mid_price book_with_bids |> float_of_int in
  let initial_corridor = {
    Slow_signal.log_w = log initial_mid;
    half_width_log = 0.01;
    variance = 1e-5;
    timestamp_ns = 0L;
    abs = 0.0;
    oi_ref = 0.0;
    oi_beta = 0.0;
    intercept_adj = 0.0;
  } in
  
  let shared_corridor = Atomic.make initial_corridor in
  let slow_mailbox = Atomic.make None in
  let run_finished = Atomic.make false in

  (* Spawn the slow-signal calculations on a separate CPU domain *)
  let slow_domain = Domain.spawn (fun () ->
    Affinity.pin_thread 2;
    let rec slow_loop state =
      if Atomic.get run_finished then ()
      else
        match Atomic.get slow_mailbox with
        | Some input ->
            Atomic.set slow_mailbox None; (* Clear mailbox *)
            let (next_state, corr) = Strategy.calculate_slow_signal
              Strategy.default_params
              state
              ~mid_price:input.mid_price
              ~interval_vol:input.interval_vol
            in
            Atomic.set shared_corridor corr;
            slow_loop next_state
        | None ->
            Domain.cpu_relax (); (* Yield CPU slice *)
            slow_loop state
    in
    slow_loop Strategy.default_state
  ) in

  let count = ref 0 in
  let current_eb = ref { Execution_book.empty with market_book = book_with_bids } in
  let strategy_state = ref Strategy.default_state in
  let next_slow_trigger = ref 0 in
  let slow_trigger_interval = 1_000_000_000 in (* 1 second of historical time *)
  let latency_ns = latency_us * 1000 in
  let pending_actions = ref [] in
  let total_slippage = ref 0 in
  let accumulated_vol = ref 0.0 in

  let rec process_pending time_ns =
    match !pending_actions with
    | (t_exec, action) :: rest when t_exec <= time_ns ->
        let mid_before = get_mid_price !current_eb.market_book in
        let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
        current_eb := new_eb;
        List.iter (fun (report : Algo_book.executed_order_report) ->
          let side_sign = if action.direction = Buy then 1 else -1 in
          let slippage = side_sign * (report.price - mid_before) in
          total_slippage := !total_slippage + (slippage * report.filled_size);
          (match recorder with
           | Some rec_obj ->
               let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
               let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
                let r = {
                  Backtest_recorder.time_ns;
                  event_type = "FILL";
                  direction = (if action.direction = Buy then "BUY" else "SELL");
                  price = report.price;
                  size = report.filled_size;
                  best_bid;
                  best_ask;
                  position = !current_eb.algo_book.position;
                  pnl = get_mtm_pnl !current_eb;
                  slippage = !total_slippage;
                } in
               Backtest_recorder.write_record rec_obj r
           | None -> ())
        ) algo_fills;
        pending_actions := rest;
        process_pending time_ns
    | _ -> ()
  in

  (* Drive the fast-execution book matching loop *)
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
      accumulated_vol := !accumulated_vol +. float_of_int sz;

    process_pending time_ns;

    if !next_slow_trigger = 0 then next_slow_trigger := time_ns;

    (* Trigger slow-signal calculations on historical time interval *)
    if time_ns >= !next_slow_trigger then begin
      let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
      let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
      if best_bid > 0 && best_ask > 0 then begin
        let mid = (float_of_int best_bid +. float_of_int best_ask) /. 2.0 in
        (* Write task input parameters to the slow domain mailbox *)
        Atomic.set slow_mailbox (Some { mid_price = mid; interval_vol = !accumulated_vol });
        accumulated_vol := 0.0;
        next_slow_trigger := !next_slow_trigger + slow_trigger_interval
      end
    end;

    (* Fast Quoter Execution: Read latest corridor atomic target from slow domain *)
    let corr = Atomic.get shared_corridor in
    let close_out_start = 56_700_000_000_000 in
    let market_close = 57_600_000_000_000 in
    let policy =
      if time_ns >= close_out_start then
        Slow_signal.Directional (Slow_signal.AlmgrenChriss {
          target_qty = !current_eb.algo_book.position;
          end_time_ns = market_close;
          risk_aversion = Strategy.default_params.risk_aversion;
        })
      else
        Slow_signal.Passive (Slow_signal.AvellanedaStoikov {
          max_pos = Strategy.default_params.max_position;
          target_pos = 0;
        })
    in
    let (next_strat, actions) = Strategy.calculate_fast_quotes
      Strategy.default_params
      !strategy_state
      !current_eb.market_book
      corr
      policy
      ~position:!current_eb.algo_book.position
      ~time_ns
    in
    strategy_state := next_strat;
    if actions <> [] then begin
      (match recorder with
       | Some rec_obj ->
           let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
           let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
           let r = {
             Backtest_recorder.time_ns;
             event_type = "QUOTE";
             direction = "NONE";
             price = 0;
             size = 0;
             best_bid;
             best_ask;
             position = !current_eb.algo_book.position;
             pnl = get_mtm_pnl !current_eb;
             slippage = !total_slippage;
           } in
           Backtest_recorder.write_record rec_obj r
       | None -> ())
    end;

    (* Route generated order actions *)
    List.iter (fun act ->
      let action_msg = match act with
        | Mm_utils.Submit (p, s, side) ->
            { event_type = Submit; direction = side; time_ns = 0; order = { id = 0; size = s; price = p } }
        | Mm_utils.Cancel oid ->
            { event_type = Cancel; direction = Buy; time_ns = 0; order = { id = oid; size = 0; price = 0 } }
        | Mm_utils.Modify (oid, s) ->
            { event_type = Submit; direction = Buy; time_ns = 0; order = { id = oid; size = s; price = 0 } }
      in
      let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
      let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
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

    let mid_before = get_mid_price !current_eb.market_book in
    let (next_eb, market_fills) = Execution_book.process_new_market_message !current_eb msg in
    current_eb := next_eb;
    List.iter (fun (report : Algo_book.executed_order_report) ->
      let side_sign = if msg.direction = Buy then -1 else 1 in
      let slippage = side_sign * (report.price - mid_before) in
      total_slippage := !total_slippage + (slippage * report.filled_size);
      (match recorder with
       | Some rec_obj ->
           let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
           let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
           let r = {
             Backtest_recorder.time_ns;
             event_type = "FILL";
             direction = (if msg.direction = Buy then "SELL" else "BUY");
             price = report.price;
             size = report.filled_size;
             best_bid;
             best_ask;
             position = !current_eb.algo_book.position;
             pnl = get_mtm_pnl !current_eb;
             slippage = !total_slippage;
           } in
           Backtest_recorder.write_record rec_obj r
       | None -> ())
    ) market_fills;

    incr count;
    offset := cur + 34
  done;

  (* Shutdown the slow-signal calculations domain *)
  Atomic.set run_finished true;
  Domain.join slow_domain;
  (match recorder with
   | Some rec_obj -> Backtest_recorder.close rec_obj
   | None -> ());
  Unix.close fd;

  let end_wall = Unix.gettimeofday () in
  let elapsed = end_wall -. start_wall in
  let final_mid = get_mid_price !current_eb.market_book in
  let pos_before = !current_eb.algo_book.position in
  let pnl_before = !current_eb.algo_book.pnl in
  let (final_pos, final_pnl) =
    if pos_before <> 0 then begin
      Printf.printf "[CLEANUP] Liquidating remaining %d shares at final mid-price %d\n%!" pos_before final_mid;
      (0, pnl_before + (pos_before * final_mid))
    end else
      (pos_before, pnl_before)
  in

  Printf.printf "=== Simulation Finished ===\n";
  Printf.printf "Processed Messages: %d\n" !count;
  Printf.printf "Final Realized PnL: %.2f USD\n" (float_of_int final_pnl /. 10000.0);
  Printf.printf "Final Position: %d shares\n" final_pos;
  Printf.printf "Total Slippage: %d ticks\n" !total_slippage;
  Printf.printf "Elapsed Time: %.2f seconds\n" elapsed;
  Printf.printf "Throughput: %.2f msg/sec\n" (float_of_int !count /. elapsed)

let () =
  let argc = Array.length Sys.argv in
  if argc < 2 then
    Printf.printf "Usage: %s <tvms_file> [-latency-us <us>] [-csv-out <csv_path>]\n" Sys.argv.(0)
  else
    let path = Sys.argv.(1) in
    let latency_us = ref 5 in
    let csv_out = ref None in
    let i = ref 2 in
    while !i < argc do
      if Sys.argv.(!i) = "-latency-us" && !i + 1 < argc then begin
        latency_us := int_of_string Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-csv-out" && !i + 1 < argc then begin
        csv_out := Some Sys.argv.(!i + 1);
        i := !i + 2
      end else
        i := !i + 1
    done;
    run_backtest path !latency_us !csv_out
