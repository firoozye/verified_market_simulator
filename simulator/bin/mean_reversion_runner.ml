open Models
open Simulator_lib

module Strategy = Mean_reversion_strategy.Make (Order_book.L3Book)

let scratch_buf = Bytes.create 8

let read_int64_le buf offset =
  for i = 0 to 7 do
    Bytes.set scratch_buf i buf.{offset + i}
  done;
  Bytes.get_int64_le scratch_buf 0

let read_uint64_le buf offset =
  read_int64_le buf offset

let read_uint32_le buf offset =
  for i = 0 to 3 do
    Bytes.set scratch_buf i buf.{offset + i}
  done;
  Bytes.get_int32_le scratch_buf 0 |> Int32.to_int

let read_uint8 buf offset =
  Char.code buf.{offset}

let read_int8 buf offset =
  let b = Char.code buf.{offset} in
  if b > 127 then b - 256 else b

let int_of_int64_safe (v : int64) : int =
  let min_int_64 = Int64.of_int min_int in
  let max_int_64 = Int64.of_int max_int in
  if v < min_int_64 || v > max_int_64 then
    failwith "Value overflowed OCaml 63-bit native int"
  else
    Int64.to_int v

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

let process_file path latency_us csv_out_path_opt =
  let recorder = match csv_out_path_opt with
    | Some csv_path -> Some (Backtest_recorder.create csv_path)
    | None -> None
  in
  Printf.printf "Memory mapping TVMS file: %s\n%!" path;
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let stats = Unix.fstat fd in
  let size = stats.Unix.st_size in
  let mapping = Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|] in
  let buf = Bigarray.array1_of_genarray mapping in

  let magic = String.init 4 (fun i -> buf.{i}) in
  if magic <> "TVMS" then failwith "Invalid magic bytes";

  let version = read_uint8 buf 4 in
  let epoch = read_uint64_le buf 5 |> int_of_int64_safe in
  Printf.printf "Header loaded. Version: %d, Midnight Epoch: %d\n%!" version epoch;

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

  Printf.printf "Initial book loaded. Streaming messages...\n%!";
  let count = ref 0 in
  let current_eb = ref { Execution_book.empty with market_book = book_with_bids } in
  let strategy_state = ref Strategy.default_state in
  let next_wakeup_time = ref 0 in
  let wakeup_interval = 1_000_000_000 in (* 1 second *)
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
                 pnl = float_of_int !current_eb.algo_book.pnl /. 10000.0;
                 slippage = !total_slippage;
               } in
               Backtest_recorder.write_record rec_obj r
           | None -> ())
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

    (* Accumulate market transaction volume *)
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
      (match recorder with
       | Some rec_obj ->
           let best_bid = match Market_book.PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
           let best_ask = match Market_book.PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
           let r = {
             Backtest_recorder.time_ns;
             event_type = "WAKEUP";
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
       | None -> ());

      (* Convert reconciler actions to matching engine message events *)
      List.iter (fun act ->
        let action_msg = match act with
          | Mm_utils.Submit (p, s, side) ->
              { event_type = Submit; direction = side; time_ns = 0; order = { id = 0; size = s; price = p } } (* ID will be mapped *)
          | Mm_utils.Cancel oid ->
              { event_type = Cancel; direction = Buy; time_ns = 0; order = { id = oid; size = 0; price = 0 } }
          | Mm_utils.Modify (oid, s) ->
              (* Strategy maps Modify internally, but we handle structural safety here *)
              { event_type = Submit; direction = Buy; time_ns = 0; order = { id = oid; size = s; price = 0 } }
        in
        (* Gateway check: reject aggressive crossed orders if passive-only quoter safety is active *)
        let is_crossed =
          if time_ns >= 56_700_000_000_000 then false
          else match action_msg.event_type with
            | Submit ->
                (action_msg.direction = Buy && best_ask > 0 && action_msg.order.price >= best_ask) ||
                (action_msg.direction = Sell && best_bid > 0 && action_msg.order.price <= best_bid)
            | _ -> false
        in
        if is_crossed then
          Printf.printf "[RISK] Blocked aggressive strategy quote order: price=%d (bid=%d ask=%d)\n%!"
            action_msg.order.price best_bid best_ask
        else begin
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

    if !count mod 100000 = 0 && !count > 0 then
      Printf.printf "Processed %d messages\n%!" !count;
    incr count;
    offset := cur + 34
  done;

  (* Process remaining pending actions *)
  let rec process_remaining_pending () =
    match !pending_actions with
    | (_, action) :: rest ->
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
                  Backtest_recorder.time_ns = 0;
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
        process_remaining_pending ()
    | _ -> ()
  in
  process_remaining_pending ();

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

  Printf.printf "\n=== Simulation Finished ===\n";
  Printf.printf "Processed Messages: %d\n" !count;
  Printf.printf "Final Realized PnL: %.2f USD\n" (float_of_int final_pnl /. 10000.0);
  Printf.printf "Final Position: %d shares\n" final_pos;
  Printf.printf "Total Slippage: %d ticks\n" !total_slippage;
  Printf.printf "===========================\n%!";
  (match recorder with
   | Some rec_obj -> Backtest_recorder.close rec_obj
   | None -> ());
  Unix.close fd

let () =
  let argc = Array.length Sys.argv in
  if argc < 2 then
    Printf.printf "Usage: %s <tvms_dense_bin> [-latency-us <us>] [-csv-out <csv_path>]\n" Sys.argv.(0)
  else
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
    process_file Sys.argv.(1) !latency_us !csv_out
