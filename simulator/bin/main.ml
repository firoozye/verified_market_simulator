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
    failwith "LOBSTER value overflowed OCaml 63-bit native int"
  else
    Int64.to_int v

open Models
open Simulator_lib

(* Binary IPC Mappings *)
let int_of_event_type = function
  | Submit -> 1
  | Cancel -> 2
  | Delete -> 3
  | ExecuteVisible -> 4
  | ExecuteHidden -> 5
  | CrossTrade -> 6
  | TradingHalt -> 7
  | _ -> 0

let int_of_side = function
  | Buy -> 1
  | Sell -> -1

let read_int32_le_chan ic =
  let buf = Bytes.create 4 in
  really_input ic buf 0 4;
  Bytes.get_int32_le buf 0 |> Int32.to_int

let read_action_chan ic =
  let buf = Bytes.create 26 in
  really_input ic buf 0 26;
  let action_type_int = Bytes.get_uint8 buf 0 in
  let direction_int = Bytes.get_int8 buf 1 in
  let id = Bytes.get_int64_le buf 2 |> int_of_int64_safe in
  let price = Bytes.get_int64_le buf 10 |> int_of_int64_safe in
  let size = Bytes.get_int64_le buf 18 |> int_of_int64_safe in
  {
    event_type = event_type_of_int action_type_int;
    direction = side_of_int direction_int;
    time_ns = 0;
    order = { id; size; price };
  }

let write_state_bin oc time_ns msg best_bid best_bid_vol best_ask best_ask_vol position pnl =
  let buf = Bytes.create 82 in
  Bytes.set_uint8 buf 0 (int_of_event_type msg.event_type);
  Bytes.set_int8 buf 1 (int_of_side msg.direction);
  Bytes.set_int64_le buf 2 (Int64.of_int time_ns);
  Bytes.set_int64_le buf 10 (Int64.of_int msg.order.id);
  Bytes.set_int64_le buf 18 (Int64.of_int msg.order.size);
  Bytes.set_int64_le buf 26 (Int64.of_int msg.order.price);
  Bytes.set_int64_le buf 34 (Int64.of_int best_bid);
  Bytes.set_int64_le buf 42 (Int64.of_int best_bid_vol);
  Bytes.set_int64_le buf 50 (Int64.of_int best_ask);
  Bytes.set_int64_le buf 58 (Int64.of_int best_ask_vol);
  Bytes.set_int64_le buf 66 (Int64.of_int position);
  Bytes.set_int64_le buf 74 (Int64.of_int pnl);
  output_bytes oc buf;
  flush oc

let write_fills_bin oc fills =
  let num_fills = List.length fills in
  let count_buf = Bytes.create 4 in
  Bytes.set_int32_le count_buf 0 (Int32.of_int num_fills);
  output_bytes oc count_buf;
  List.iter (fun (report : Algo_book.executed_order_report) ->
    let buf = Bytes.create 25 in
    Bytes.set_uint8 buf 0 (if report.is_fully_filled then 1 else 0);
    Bytes.set_int64_le buf 1 (Int64.of_int report.order_id);
    Bytes.set_int64_le buf 9 (Int64.of_int report.filled_size);
    Bytes.set_int64_le buf 17 (Int64.of_int report.price);
    output_bytes oc buf
  ) fills;
  flush oc

let process_file path verify_path_opt strategy_cmd_opt stride_idx_opt stride_cnt_opt warmup_seconds stride_out_opt latency_us =
  Printf.printf "Memory mapping file: %s\n" path;
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let stats = Unix.fstat fd in
  let size = stats.Unix.st_size in
  let mapping = Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|] in
  let buf = Bigarray.array1_of_genarray mapping in
  
  let magic = String.init 4 (fun i -> buf.{i}) in
  if magic <> "TVMS" then failwith "Invalid magic bytes";
  
  let version = read_uint8 buf 4 in
  let epoch = read_uint64_le buf 5 |> int_of_int64_safe in
  Printf.printf "Header OK! Version: %d, Midnight Epoch: %d\n" version epoch;
  
  let offset = ref 13 in
  
  let num_asks = read_uint32_le buf !offset in
  offset := !offset + 4;
  Printf.printf "Initial Asks: %d\n" num_asks;
  
  let rec read_initial_orders acc count dir offset =
    if count = 0 then (acc, offset)
    else
      let id = read_uint64_le buf offset |> int_of_int64_safe in
      let sz = read_uint64_le buf (offset + 8) |> int_of_int64_safe in
      let price = read_int64_le buf (offset + 16) |> int_of_int64_safe in
      let msg = { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } in
      let new_acc = Market_book.process_initial_order acc msg in
      read_initial_orders new_acc (count - 1) dir (offset + 24)
  in
  
  let (book_with_asks, new_offset) = read_initial_orders Market_book.empty num_asks Sell !offset in
  offset := new_offset;
  
  let num_bids = read_uint32_le buf !offset in
  offset := !offset + 4;
  Printf.printf "Initial Bids: %d\n" num_bids;
  
  let (book_with_bids, new_offset) = read_initial_orders book_with_asks num_bids Buy !offset in
  offset := new_offset;
  
  (* Setup Verification Track *)
  let verify_fd, verify_buf, verify_size, verify_offset =
    match verify_path_opt with
    | None -> (None, None, 0, ref 0)
    | Some vp ->
        Printf.printf "Memory mapping verification file: %s\n" vp;
        let v_fd = Unix.openfile vp [Unix.O_RDONLY] 0 in
        let v_stats = Unix.fstat v_fd in
        let v_size = v_stats.Unix.st_size in
        let v_mapping = Unix.map_file v_fd Bigarray.char Bigarray.c_layout false [|v_size|] in
        let v_buf = Bigarray.array1_of_genarray v_mapping in
        (Some v_fd, Some v_buf, v_size, ref 0)
  in

  let discrepancies = ref 0 in
  let verified_count = ref 0 in
  let out_ch = open_out "data/drift_report.csv" in
  Printf.fprintf out_ch "Time_ns,OrderID,Level,Type,Expected_Price,Expected_Size,Actual_Price,Actual_Size\n";

  (* Stride slicing parameters *)
  let initial_offset = !offset in
  let num_messages = (size - initial_offset) / 34 in
  
  let first_time = if num_messages > 0 then read_uint64_le buf (initial_offset + 2) |> int_of_int64_safe else 0 in
  let last_time = if num_messages > 0 then read_uint64_le buf (initial_offset + ((num_messages - 1) * 34) + 2) |> int_of_int64_safe else 0 in
  
  let stride_start_time = ref 0 in
  let stride_end_time = ref max_int in
  let warmup_start_time = ref 0 in
  
  (match stride_idx_opt, stride_cnt_opt with
   | Some idx, Some cnt ->
       let total_dur = last_time - first_time in
       let stride_len = total_dur / cnt in
       let start_t = first_time + ((idx - 1) * stride_len) in
       let end_t = start_t + stride_len in
       let warmup_t = start_t - (warmup_seconds * 1_000_000_000) in
       stride_start_time := start_t;
       stride_end_time := end_t;
       warmup_start_time := warmup_t;
       Printf.printf "Stride %d/%d: Warmup from %d, Active %d to %d\n" idx cnt warmup_t start_t end_t
   | _ -> ());

  let find_message_index_for_time target_time =
    let rec search low high =
      if low >= high then low
      else
        let mid = (low + high) / 2 in
        let mid_offset = initial_offset + (mid * 34) in
        let mid_time = read_uint64_le buf (mid_offset + 2) |> int_of_int64_safe in
        if mid_time < target_time then search (mid + 1) high
        else search low mid
    in
    search 0 num_messages
  in
  
  (match stride_idx_opt, stride_cnt_opt with
   | Some _, Some _ ->
       let start_msg_idx = find_message_index_for_time !warmup_start_time in
       offset := initial_offset + (start_msg_idx * 34);
       Printf.printf "Seeking to message index %d for warmup start\n" start_msg_idx
   | _ -> ());

  Printf.printf "Streaming messages into pure functional matching engine...\n";
  let count = ref 0 in
  let current_eb = ref { Execution_book.empty with market_book = book_with_bids } in
  
  let strategy_ch_in, strategy_ch_out = match strategy_cmd_opt with
    | None -> (None, None)
    | Some cmd ->
        Printf.printf "Launching strategy: %s\n" cmd;
        let (ic, oc) = Unix.open_process cmd in
        (Some ic, Some oc)
  in
  let current_fills = ref [] in
  let next_wakeup_time = ref 0 in
  let wakeup_interval = 1_000_000_000 in (* 1 second interval *)
  let total_slippage = ref 0 in
  
  (* Latency event queue *)
  let latency_ns = latency_us * 1000 in
  let pending_actions = ref [] in

  let get_mid_price book =
    let best_ask = match PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
    let best_bid = match PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
    if best_ask > 0 && best_bid > 0 then (best_ask + best_bid) / 2
    else if best_ask > 0 then best_ask
    else if best_bid > 0 then best_bid
    else 0
  in

  while !offset + 34 <= size do
    let cur = !offset in
    let ev_type_int = read_uint8 buf cur in
    let dir_int = read_int8 buf (cur + 1) in
    let time_ns = read_uint64_le buf (cur + 2) |> int_of_int64_safe in
    
    if time_ns >= !stride_end_time then (
      Printf.printf "Reached stride end time %d. Stopping.\n" !stride_end_time;
      offset := size
    ) else (
      let id = read_uint64_le buf (cur + 10) |> int_of_int64_safe in
      let sz = read_uint64_le buf (cur + 18) |> int_of_int64_safe in
      let price = read_int64_le buf (cur + 26) |> int_of_int64_safe in
      
      let msg = {
        event_type = event_type_of_int ev_type_int;
        direction = side_of_int dir_int;
        time_ns;
        order = { id; size = sz; price }
      } in
      
      (* Process scheduled algorithm actions whose latency delay has expired *)
      let rec process_pending () =
        match !pending_actions with
        | (t_exec, action) :: rest when t_exec <= time_ns ->
            let mid_before = get_mid_price !current_eb.market_book in
            let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
            current_eb := new_eb;
            current_fills := List.rev_append algo_fills !current_fills;
            List.iter (fun (report : Algo_book.executed_order_report) ->
              let side_sign = if action.direction = Buy then 1 else -1 in
              let slippage = side_sign * (report.price - mid_before) in
              total_slippage := !total_slippage + (slippage * report.filled_size)
            ) algo_fills;
            pending_actions := rest;
            process_pending ()
        | _ -> ()
      in
      process_pending ();

      if (match stride_idx_opt, stride_cnt_opt with Some _, Some _ -> true | _ -> false) && time_ns < !stride_start_time then (
        (* Warmup mode: only process market messages on book, no strategy execution *)
        let (next_eb, _) = Execution_book.process_new_market_message !current_eb msg in
        current_eb := next_eb
      ) else (
        (* Active mode: standard backtesting *)
        if !next_wakeup_time = 0 then next_wakeup_time := time_ns;

        let mid_before = get_mid_price !current_eb.market_book in

        if time_ns >= !next_wakeup_time then begin
           (match strategy_ch_in, strategy_ch_out with
            | Some ic, Some oc ->
                let best_ask = match PriceMap.min_binding_opt !current_eb.market_book.asks with Some (p, _) -> p | None -> 0 in
                let best_ask_vol = match PriceMap.min_binding_opt !current_eb.market_book.asks with Some (_, level) -> level.total_volume | None -> 0 in
                let best_bid = match PriceMap.max_binding_opt !current_eb.market_book.bids with Some (p, _) -> p | None -> 0 in
                let best_bid_vol = match PriceMap.max_binding_opt !current_eb.market_book.bids with Some (_, level) -> level.total_volume | None -> 0 in
                
                (* Write binary state update and fills *)
                write_state_bin oc time_ns msg best_bid best_bid_vol best_ask best_ask_vol !current_eb.algo_book.position !current_eb.algo_book.pnl;
                write_fills_bin oc (List.rev !current_fills);
                current_fills := [];
                (try
                   let num_actions = read_int32_le_chan ic in
                   let rec read_actions acc count =
                     if count = 0 then List.rev acc
                     else
                       let action = read_action_chan ic in
                       read_actions (action :: acc) (count - 1)
                   in
                   let actions = read_actions [] num_actions in
                   List.iter (fun action ->
                     let t_exec = time_ns + latency_ns in
                     pending_actions := List.sort (fun (t1, _) (t2, _) -> compare t1 t2) ((t_exec, action) :: !pending_actions)
                   ) actions
                 with End_of_file -> ());
            | _ -> ());
           next_wakeup_time := !next_wakeup_time + wakeup_interval;
           if !next_wakeup_time <= time_ns then next_wakeup_time := time_ns + wakeup_interval
        end;

        let (next_eb, market_fills) = Execution_book.process_new_market_message !current_eb msg in
        current_eb := next_eb;
        current_fills := List.rev_append market_fills !current_fills;
        List.iter (fun (report : Algo_book.executed_order_report) ->
          let side_sign = if msg.direction = Buy then -1 else 1 in
          let slippage = side_sign * (report.price - mid_before) in
          total_slippage := !total_slippage + (slippage * report.filled_size)
        ) market_fills;
        
        (* Verification Logic *)
        (match verify_buf with
         | Some v_buf ->
             let rec try_verify () =
               if !verify_offset + 336 <= verify_size then begin
                 let target_time = read_int64_le v_buf !verify_offset |> int_of_int64_safe in
                 let target_id = read_int64_le v_buf (!verify_offset + 8) |> int_of_int64_safe in
                 if target_time < time_ns then begin
                   verify_offset := !verify_offset + 336;
                   try_verify ()
                 end else if target_time = time_ns && id = target_id then begin
                   incr verified_count;
                   let actual_levels = Market_book.get_top_n_levels !current_eb.market_book 10 in
                   let rec compare_levels idx actual_list =
                     if idx >= 40 then ()
                     else
                       let expected = read_int64_le v_buf (!verify_offset + 16 + (idx * 8)) |> int_of_int64_safe in
                       let actual = match actual_list with hd :: _ -> hd | [] -> 0 in
                       let is_match =
                         expected = actual ||
                         (expected = 9999999999 && actual = 0) ||
                         (expected = -9999999999 && actual = 0)
                       in
                       if not is_match then begin
                         incr discrepancies;
                         let level_num = (idx / 4) + 1 in
                         let type_str = match idx mod 4 with
                           | 0 -> "Ask Price"
                           | 1 -> "Ask Size"
                           | 2 -> "Bid Price"
                           | 3 -> "Bid Size"
                           | _ -> ""
                         in
                         Printf.fprintf out_ch "%d,%d,%d,%s,%d,%d\n" time_ns id level_num type_str expected actual
                       end;
                       let next_actual = match actual_list with _ :: tl -> tl | [] -> [] in
                       compare_levels (idx + 1) next_actual
                   in
                   compare_levels 0 actual_levels;
                   verify_offset := !verify_offset + 336
                 end
               end
             in try_verify ()
         | None -> ()
        );

        if !count mod 100000 = 0 then Printf.printf "Processed %d messages\n%!" !count;
        count := !count + 1
      );
      offset := cur + 34
    )
  done;
  close_out out_ch;

  (* Process any remaining pending actions *)
  let rec process_remaining_pending () =
    match !pending_actions with
    | (_, action) :: rest ->
        let mid_before = get_mid_price !current_eb.market_book in
        let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
        current_eb := new_eb;
        current_fills := List.rev_append algo_fills !current_fills;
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
  
  Printf.printf "Successfully matched %d messages completely functionally! EOF reached.\n" !count;
  let total_orders = Market_book.OrderMap.cardinal !current_eb.market_book.orders in
  Printf.printf "Final Open Orders in Market Book: %d\n" total_orders;
  
  let pnl = !current_eb.algo_book.pnl in
  let pos = !current_eb.algo_book.position in
  Printf.printf "=== Strategy Performance ===\n";
  Printf.printf "Final Realized PnL: %.2f USD\n" (float_of_int pnl /. 10000.0);
  Printf.printf "Final Position: %d shares\n" pos;
  Printf.printf "============================\n";

  let final_mid = get_mid_price !current_eb.market_book in

  (match stride_out_opt with
   | Some out_path ->
       let organic_pnl = pnl in
       let synthetic_close_out_pnl = pos * final_mid in
       let total_pnl = organic_pnl + synthetic_close_out_pnl in
       let json = `Assoc [
         ("stride_index", `Int (match stride_idx_opt with Some idx -> idx | _ -> 0));
         ("organic_realized_pnl", `Int organic_pnl);
         ("synthetic_close_out_pnl", `Int synthetic_close_out_pnl);
         ("total_pnl", `Int total_pnl);
         ("total_slippage", `Int !total_slippage);
         ("final_position", `Int pos);
         ("final_mid_price", `Int final_mid)
       ] in
       let out_ch = open_out out_path in
       output_string out_ch (Yojson.Safe.pretty_to_string json ^ "\n");
       close_out out_ch;
       Printf.printf "Wrote stride output metrics to %s\n" out_path
   | None -> ());
  
  let final_levels = Market_book.get_top_n_levels !current_eb.market_book 10 in
  let snapshot_out = open_out "data/ocaml_test_book.csv" in
  let str_levels = List.map string_of_int final_levels in
  Printf.fprintf snapshot_out "%s\n" (String.concat "," str_levels);
  close_out snapshot_out;

  (match verify_fd with
   | Some v_fd ->
       Printf.printf "Verification completed. Found %d total discrepancies across %d verified snapshots.\n" !discrepancies !verified_count;
       Unix.close v_fd
   | None -> ());
  Unix.close fd

let () =
  let argc = Array.length Sys.argv in
  if argc < 2 then
    Printf.printf "Usage: %s <tvms_dense_bin> [-verify <verification.bin>] [-strategy <cmd>]\n" Sys.argv.(0)
  else
    let verify_opt = ref None in
    let strategy_opt = ref None in
    let stride_idx_opt = ref None in
    let stride_cnt_opt = ref None in
    let warmup_sec = ref 3600 in
    let stride_out_opt = ref None in
    let latency_us = ref 5 in
    let i = ref 2 in
    while !i < argc do
      if Sys.argv.(!i) = "-verify" && !i + 1 < argc then begin
        verify_opt := Some Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-strategy" && !i + 1 < argc then begin
        strategy_opt := Some Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-stride-index" && !i + 1 < argc then begin
        stride_idx_opt := Some (int_of_string Sys.argv.(!i + 1));
        i := !i + 2
      end else if Sys.argv.(!i) = "-stride-count" && !i + 1 < argc then begin
        stride_cnt_opt := Some (int_of_string Sys.argv.(!i + 1));
        i := !i + 2
      end else if Sys.argv.(!i) = "-warmup-seconds" && !i + 1 < argc then begin
        warmup_sec := int_of_string Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-stride-out" && !i + 1 < argc then begin
        stride_out_opt := Some Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-latency-us" && !i + 1 < argc then begin
        latency_us := int_of_string Sys.argv.(!i + 1);
        i := !i + 2
      end else
        i := !i + 1
    done;
    process_file Sys.argv.(1) !verify_opt !strategy_opt !stride_idx_opt !stride_cnt_opt !warmup_sec !stride_out_opt !latency_us
