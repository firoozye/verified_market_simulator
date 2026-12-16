open Models
open Simulator_lib

module Strategy = Mean_reversion_strategy.Make (Order_book.L3Book)



let get_mid_price = Backtest_utils.get_mid_price
let get_mtm_pnl = Backtest_utils.get_mtm_pnl

let process_file path latency_us csv_out_path_opt =
  let recorder = match csv_out_path_opt with
    | Some csv_path -> Some (Backtest_recorder.create csv_path)
    | None -> None
  in
  Printf.printf "Memory mapping TVMS file: %s\n%!" path;
  let (fd, size, buf) = Tvms.mmap_file path in
  let hdr = Tvms.read_header buf size in
  Printf.printf "Header loaded. Version: %d, Midnight Epoch: %d\n%!" hdr.version hdr.epoch_sec;

  let (asks, bids) = Tvms.read_initial_order_lists buf hdr in
  let initial_eb = Execution_book.initialize_from_orders_exn Execution_book.empty asks bids in
  let offset = ref hdr.initial_offset in

  Printf.printf "Initial book loaded. Streaming messages...\n%!";
  let count = ref 0 in
  let current_eb = ref initial_eb in
  let strategy_state = ref Strategy.default_state in
  let next_wakeup_time = ref 0 in
  let wakeup_interval = 1_000_000_000 in (* 1 second *)
  let latency_ns = latency_us * 1000 in
  let pending_actions = ref [] in
  let total_slippage = ref 0 in
  let interval_vol = ref 0.0 in

  let process_pending time_ns =
    Backtest_utils.deliver_pending_actions ~recorder ~time_ns ~current_eb ~pending_actions ~total_slippage
  in

  while !offset + Tvms.message_size <= size do
    let cur = !offset in
    let msg = Tvms.read_message_at buf cur in
    let ev_type = msg.event_type in
    let sz = msg.order.size in
    let time_ns = msg.time_ns in

    (* Accumulate market transaction volume *)
    if ev_type = ExecuteVisible || ev_type = ExecuteHidden then
      interval_vol := !interval_vol +. float_of_int sz;

    process_pending time_ns;

    if !next_wakeup_time = 0 then next_wakeup_time := time_ns;

    if time_ns >= !next_wakeup_time then begin
      let best_ask = Market_book.best_ask !current_eb.market_book in
      let best_bid = Market_book.best_bid !current_eb.market_book in
      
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
           let best_bid = Market_book.best_bid !current_eb.market_book in
           let best_ask = Market_book.best_ask !current_eb.market_book in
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
    Backtest_utils.record_fills ~recorder ~time_ns ~side:msg.direction ~is_algo_fill:false
      ~mid_before ~eb:!current_eb ~total_slippage market_fills;

    if !count mod 100000 = 0 && !count > 0 then
      Printf.printf "Processed %d messages\n%!" !count;
    incr count;
    offset := cur + 34
  done;

  (* Process remaining pending actions *)
  Backtest_utils.deliver_all_pending_actions ~recorder ~time_ns:0 ~current_eb ~pending_actions ~total_slippage;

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
  Tvms.close_mmap fd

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
