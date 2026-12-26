open Models

let int_of_event_type = function
  | Submit -> 1
  | Cancel -> 2
  | Delete -> 3
  | ExecuteVisible -> 4
  | ExecuteHidden -> 5
  | CrossTrade -> 6
  | TradingHalt -> 7
  | _ -> 0

let resolve_commit_hash (config : Cli_config.t) : string =
  match config.commit_hash with
  | Some h when String.trim h <> "" -> String.trim h
  | _ ->
    (match Sys.getenv_opt "VMS_COMMIT_HASH" with
     | Some h when String.trim h <> "" -> String.trim h
     | _ ->
       try
         let ic = Unix.open_process_in "git rev-parse --short HEAD 2>/dev/null" in
         let h = input_line ic in
         let _ = Unix.close_process_in ic in
         let dirty =
           try
             let ic_st = Unix.open_process_in "git status --porcelain 2>/dev/null" in
             let has_lines = (try ignore (input_line ic_st); true with End_of_file -> false) in
             let _ = Unix.close_process_in ic_st in
             if has_lines then "-dirty" else ""
           with _ -> ""
         in
         if String.length h > 0 then String.trim h ^ dirty else "unknown"
       with _ -> "unknown")

let resolve_dataset_hash (config : Cli_config.t) (path : string) : string =
  match config.dataset_hash with
  | Some h when String.trim h <> "" -> String.trim h
  | _ ->
    (match Sys.getenv_opt "VMS_DATASET_HASH" with
     | Some h when String.trim h <> "" -> String.trim h
     | _ ->
       if config.compute_hash then begin
         try
           let ic = Unix.open_process_in (Printf.sprintf "sha256sum %s 2>/dev/null" (Filename.quote path)) in
           let line = input_line ic in
           let _ = Unix.close_process_in ic in
           match String.split_on_char ' ' line with
           | h :: _ when String.length h = 64 -> h
           | _ -> "unknown"
         with _ -> "unknown"
       end else
         "not_computed")

let run (config : Cli_config.t) =
  let audit_checked = ref 0 in
  let audit_failed = ref 0 in
  let audit_first_failure = ref (-1) in
  let audit_failed_by_type = Array.make 8 0 in

  let audit_message book msg =
    if config.audit_valid_messages then begin
      if not (Market_book.check_valid_message book msg) then begin
        if !audit_first_failure < 0 then audit_first_failure := !audit_checked;
        incr audit_failed;
        let t = int_of_event_type msg.event_type in
        audit_failed_by_type.(t) <- audit_failed_by_type.(t) + 1
      end;
      incr audit_checked
    end
  in

  let print_audit_report () =
    if config.audit_valid_messages then begin
      Printf.printf "--- ValidMessage Audit ---\n";
      Printf.printf "Messages checked: %d\n" !audit_checked;
      Printf.printf "Failed ValidMessage: %d\n" !audit_failed;
      if !audit_failed > 0 then begin
        Printf.printf "First failure at message index: %d\n" !audit_first_failure;
        let names = [| "Unknown"; "Submit"; "Cancel"; "Delete"; "ExecuteVisible"; "ExecuteHidden"; "CrossTrade"; "TradingHalt" |] in
        Array.iteri (fun i n -> if n > 0 then Printf.printf "  %s: %d\n" names.(i) n) audit_failed_by_type;
        Printf.printf "The engine theorems cover this run only up to the first failure.\n"
      end else
        Printf.printf "Every message satisfied ValidMessage: the engine theorems cover this run.\n"
    end
  in

  Printf.printf "Memory mapping file: %s\n" config.data_path;
  let fd, size, buf = Tvms.mmap_file config.data_path in
  let header = Tvms.read_header buf size in
  Printf.printf "Header OK! Version: %d, Midnight Epoch: %d\n" header.version header.epoch_sec;
  Printf.printf "Initial Asks: %d\n" header.num_asks;

  let offset = ref Tvms.fixed_header_size in
  let rec read_initial_orders acc count dir =
    if count = 0 then acc
    else
      let id = Tvms.get_i64 buf !offset in
      let sz = Tvms.get_i64 buf (!offset + 8) in
      let price = Tvms.get_i64 buf (!offset + 16) in
      offset := !offset + Tvms.ask_bid_record_size;
      let msg = { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } in
      audit_message acc msg;
      if price <= 0 || sz <= 0 then
        invalid_arg (Printf.sprintf "Invalid initial order: id=%d price=%d size=%d" id price sz);
      let (new_acc, _, accepted) = Market_book.safe_process_message acc msg in
      if not accepted then
        invalid_arg (Printf.sprintf "Rejected initial order (duplicate ID or overflow): id=%d price=%d size=%d" id price sz);
      read_initial_orders new_acc (count - 1) dir
  in

  let na = Tvms.get_u32 buf !offset in
  offset := !offset + 4;
  assert (na = header.num_asks);
  let book_with_asks = read_initial_orders Market_book.empty header.num_asks Sell in

  let nb = Tvms.get_u32 buf !offset in
  offset := !offset + 4;
  assert (nb = header.num_bids);
  Printf.printf "Initial Bids: %d\n" header.num_bids;
  let book_with_bids = read_initial_orders book_with_asks header.num_bids Buy in

  (* Setup Verification Track *)
  let verify_fd, verify_buf, verify_size, verify_offset =
    match config.verify_path with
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
  let rejected_by_type = Array.make 8 0 in
  let timestamp_anomalies = ref 0 in
  let last_time_ns = ref min_int in
  let verified_count = ref 0 in
  let out_ch = open_out "data/drift_report.csv" in
  Printf.fprintf out_ch "Time_ns,OrderID,Level,Type,Expected_Price,Expected_Size,Actual_Price,Actual_Size\n";

  (* Stride slicing parameters *)
  let initial_offset = header.initial_offset in
  let num_messages = header.num_messages in

  let first_time = if num_messages > 0 then Tvms.get_i64 buf (initial_offset + 2) else 0 in
  let last_time = if num_messages > 0 then Tvms.get_i64 buf (initial_offset + ((num_messages - 1) * 34) + 2) else 0 in

  let stride_start_time = ref 0 in
  let stride_end_time = ref max_int in
  let warmup_start_time = ref 0 in

  (match config.stride_index, config.stride_count with
   | Some idx, Some cnt ->
       let (w_t, s_t, e_t) = Backtest_utils.calculate_stride_bounds first_time last_time idx cnt config.warmup_seconds in
       stride_start_time := s_t;
       stride_end_time := e_t;
       warmup_start_time := w_t;
       Printf.printf "Stride %d/%d: Warmup from %d, Active %d to %d\n" idx cnt w_t s_t e_t
   | _ -> ());

  let find_message_index_for_time target_time =
    let rec search low high =
      if low >= high then low
      else
        let mid = (low + high) / 2 in
        let mid_offset = initial_offset + (mid * 34) in
        let mid_time = Tvms.get_i64 buf (mid_offset + 2) in
        if mid_time < target_time then search (mid + 1) high
        else search low mid
    in
    search 0 num_messages
  in

  (match config.stride_index, config.stride_count with
   | Some _, Some _ ->
       let start_msg_idx = find_message_index_for_time !warmup_start_time in
       offset := initial_offset + (start_msg_idx * 34);
       Printf.printf "Seeking to message index %d for warmup start\n" start_msg_idx
   | _ -> ());

  Printf.printf "Streaming messages into pure functional matching engine...\n";
  let count = ref 0 in
  let current_eb = ref { Execution_book.empty with market_book = book_with_bids } in

  let sub_harness = match config.strategy_cmd with
    | None -> None
    | Some cmd ->
        Printf.printf "Launching strategy: %s\n" cmd;
        Some (Subprocess_harness.init cmd config.latency_us)
  in
  let current_fills = ref [] in
  let next_wakeup_time = ref 0 in
  let wakeup_interval =
    match config.feed_view with
    | Latency_scheduler.ConflatedL2 ns -> max 0 ns
    | _ -> max 0 (config.wakeup_us * 1000)
  in
  let total_slippage = ref 0 in

  let feed_lat_model =
    match config.feed_latency_model with
    | Some m -> m
    | None -> Latency_scheduler.Deterministic (config.feed_latency_us * 1000)
  in
  let order_lat_model =
    match config.order_latency_model with
    | Some m -> m
    | None -> Latency_scheduler.Deterministic (config.latency_us * 1000)
  in
  let sched = ref (
    Latency_scheduler.create
      ~feed_view:config.feed_view
      ~feed_latency:feed_lat_model
      ~order_latency:order_lat_model
      ~seed:config.seed
      ()
  ) in
  let submitted_algo_ids : (int, unit) Hashtbl.t = Hashtbl.create 256 in
  let cancelled_algo_ids : (int, unit) Hashtbl.t = Hashtbl.create 256 in
  let filled_by_id : (int, int) Hashtbl.t = Hashtbl.create 256 in
  let record_fill_sizes fills =
    List.iter (fun (r : Algo_book.executed_order_report) ->
      let prev = match Hashtbl.find_opt filled_by_id r.order_id with Some v -> v | None -> 0 in
      Hashtbl.replace filled_by_id r.order_id (prev + r.filled_size)
    ) fills
  in

  let get_mid_price (book : Market_book.t) =
    let best_ask = Market_book.best_ask book in
    let best_bid = Market_book.best_bid book in
    if best_ask > 0 && best_bid > 0 then (best_ask + best_bid) / 2
    else if best_ask > 0 then best_ask
    else if best_bid > 0 then best_bid
    else 0
  in

  let is_topn_visible_list lvls px =
    let rec has_px = function
      | ap :: _ :: bp :: _ :: rest -> ap = px || bp = px || has_px rest
      | _ -> false
    in
    has_px lvls
  in

  let is_topn_visible book n px =
    is_topn_visible_list (Market_book.get_top_n_levels book n) px
  in

  let apply_action (act_item : Models.message Latency_scheduler.scheduled) =
    let action = act_item.payload in
    let is_cancel = action.event_type = Cancel || action.event_type = Delete in
    let conflict =
      if not is_cancel then None
      else
        match Execution_book.algo_order_remaining !current_eb action.order.id with
        | None ->
            if Hashtbl.mem cancelled_algo_ids action.order.id then
              Some (Latency_scheduler.AlreadyCancelledOrInactive { order_id = action.order.id })
            else if Hashtbl.mem submitted_algo_ids action.order.id then
              let fqty = match Hashtbl.find_opt filled_by_id action.order.id with Some v -> v | None -> 0 in
              if fqty > 0 then
                Some (Latency_scheduler.TooLateToCancel { order_id = action.order.id; filled_before_arrival = fqty })
              else
                Some (Latency_scheduler.AlreadyCancelledOrInactive { order_id = action.order.id })
            else
              Some (Latency_scheduler.UnknownOrderId { order_id = action.order.id })
        | Some rem when action.event_type = Cancel && action.order.size > rem ->
            Some (Latency_scheduler.PartialCancelTrimmed {
              order_id = action.order.id;
              requested_cancel = action.order.size;
              remaining = rem;
            })
        | Some _ -> None
    in
    (match conflict with
     | Some (Latency_scheduler.TooLateToCancel _ as c)
     | Some (Latency_scheduler.AlreadyCancelledOrInactive _ as c)
     | Some (Latency_scheduler.UnknownOrderId _ as c) ->
         sched := Latency_scheduler.record_audit !sched {
           engine_id = 0;
           t_obs = act_item.origin_obs_ns;
           last_seen_seq_exch = act_item.seq_exch;
           t_exch_arr = act_item.deliver_ns;
           view = config.feed_view;
           conflict = Some c;
         }
     | _ ->
         (match conflict with
          | Some c ->
              sched := Latency_scheduler.record_audit !sched {
                engine_id = 0;
                t_obs = act_item.origin_obs_ns;
                last_seen_seq_exch = act_item.seq_exch;
                t_exch_arr = act_item.deliver_ns;
                view = config.feed_view;
                conflict = Some c;
              }
          | None -> ());
         if action.event_type = Submit then Hashtbl.replace submitted_algo_ids action.order.id ();
         let mid_before = get_mid_price !current_eb.market_book in
         let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
         current_eb := new_eb;
         if is_cancel && Execution_book.algo_order_remaining !current_eb action.order.id = None then
           Hashtbl.replace cancelled_algo_ids action.order.id ();
         record_fill_sizes algo_fills;
         current_fills := List.rev_append algo_fills !current_fills;
         List.iter (fun (report : Algo_book.executed_order_report) ->
           let side_sign = if action.direction = Buy then 1 else -1 in
           let slippage = side_sign * (report.price - mid_before) in
           total_slippage := !total_slippage + (slippage * report.filled_size)
         ) algo_fills)
  in

  let deliver_obs_frame t_obs seq_exch (f_msg, bb, bbv, ba, bav, pos, pnl, fills_snapshot) =
    match sub_harness with
    | Some h ->
        Subprocess_harness.write_projected_state h t_obs config.feed_view f_msg bb bbv ba bav pos pnl;
        Subprocess_harness.write_fills h fills_snapshot;
        let actions = Subprocess_harness.read_actions h t_obs in
        List.iter (fun (_, action) ->
          let st', _ = Latency_scheduler.schedule_action !sched ~t_exch:t_obs ~t_obs ~last_seen_seq:seq_exch action in
          sched := st'
        ) actions
    | None -> ()
  in

  let rec advance_pending ~up_to_ns =
    let next_act = Latency_scheduler.next_action_deliver_ns !sched in
    let next_feed = Latency_scheduler.next_feed_deliver_ns !sched in
    let pick_act =
      match next_act, next_feed with
      | Some ta, Some tf when ta <= up_to_ns && ta <= tf -> Some ta
      | Some ta, None when ta <= up_to_ns -> Some ta
      | _ -> None
    in
    match pick_act with
    | Some ta ->
        let ready_acts, sched' = Latency_scheduler.pop_ready_actions !sched ~up_to_exch_ns:ta in
        sched := sched';
        List.iter apply_action ready_acts;
        advance_pending ~up_to_ns
    | None ->
        (match next_feed with
         | Some tf when tf <= up_to_ns ->
             let ready_feeds, sched' = Latency_scheduler.pop_ready_feeds !sched ~up_to_obs_ns:tf in
             sched := sched';
             List.iter (fun (item : _ Latency_scheduler.scheduled) ->
               deliver_obs_frame item.deliver_ns item.seq_exch item.payload
             ) ready_feeds;
             advance_pending ~up_to_ns
         | _ -> ())
  in

  let last_conflated_msg : Models.message option ref = ref None in
  let last_conflated_seq = ref 0 in

  while !offset + 34 <= size do
    let cur = !offset in
    let time_ns = Tvms.get_i64 buf (cur + 2) in

    if time_ns >= !stride_end_time then (
      Printf.printf "Reached stride end time %d. Stopping.\n" !stride_end_time;
      offset := size
    ) else (
      let msg = Tvms.read_message_at buf cur in
      sched := Latency_scheduler.on_exchange_event !sched ~t_exch:time_ns;

      (* Process any conflated bucket closes due before time_ns *)
      (match config.feed_view with
       | Latency_scheduler.ConflatedL2 bucket_ns when bucket_ns > 0 ->
           if !next_wakeup_time = 0 then next_wakeup_time := time_ns + bucket_ns;
           while !next_wakeup_time <= time_ns do
             advance_pending ~up_to_ns:!next_wakeup_time;
             (match !last_conflated_msg with
              | Some cmsg ->
                  let (ba, bav) = match Market_book.best_ask_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
                  let (bb, bbv) = match Market_book.best_bid_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
                  let fills_snap = List.rev !current_fills in
                  current_fills := [];
                  let payload = (cmsg, bb, bbv, ba, bav, !current_eb.algo_book.position, !current_eb.algo_book.pnl, fills_snap) in
                  let st', _ = Latency_scheduler.schedule_feed !sched ~t_exch:!next_wakeup_time ~seq_exch:!last_conflated_seq payload in
                  sched := st';
                  last_conflated_msg := None
              | None -> ());
             next_wakeup_time := !next_wakeup_time + bucket_ns
           done
       | _ -> ());

      advance_pending ~up_to_ns:time_ns;
      audit_message !current_eb.market_book msg;
      if time_ns < !last_time_ns then incr timestamp_anomalies;
      last_time_ns := time_ns;

      if (match config.stride_index, config.stride_count with Some _, Some _ -> true | _ -> false) && time_ns < !stride_start_time then (
        let (next_eb, _, accepted) = Execution_book.safe_process_new_market_message !current_eb msg in
        if not accepted then rejected_by_type.(int_of_event_type msg.event_type) <- rejected_by_type.(int_of_event_type msg.event_type) + 1;
        current_eb := next_eb
      ) else (
        if !next_wakeup_time = 0 then next_wakeup_time := time_ns;

        let mid_before = get_mid_price !current_eb.market_book in
        let topn_before =
          match config.feed_view with
          | Latency_scheduler.TopNL2 n -> Some (Market_book.get_top_n_levels !current_eb.market_book n)
          | _ -> None
        in
        let vis_before =
          match config.feed_view with
          | Latency_scheduler.TopNL2 n -> is_topn_visible !current_eb.market_book n msg.order.price
          | _ -> true
        in

        (* Process source exchange event FIRST so its observation never precedes its own book update *)
        let (next_eb, market_fills, accepted) = Execution_book.safe_process_new_market_message !current_eb msg in
        if not accepted then rejected_by_type.(int_of_event_type msg.event_type) <- rejected_by_type.(int_of_event_type msg.event_type) + 1;
        current_eb := next_eb;
        record_fill_sizes market_fills;
        current_fills := List.rev_append market_fills !current_fills;
        List.iter (fun (report : Algo_book.executed_order_report) ->
          let side_sign = if msg.direction = Buy then -1 else 1 in
          let slippage = side_sign * (report.price - mid_before) in
          total_slippage := !total_slippage + (slippage * report.filled_size)
        ) market_fills;

        (match config.feed_view with
         | Latency_scheduler.ConflatedL2 _ ->
             last_conflated_msg := Some msg;
             last_conflated_seq := !count
         | Latency_scheduler.TopNL2 n ->
             let topn_after = Market_book.get_top_n_levels !current_eb.market_book n in
             let changed = match topn_before with Some tb -> tb <> topn_after | None -> true in
             let vis_after = vis_before || is_topn_visible !current_eb.market_book n msg.order.price in
             if time_ns >= !next_wakeup_time && (vis_after || changed) then begin
               let (best_ask, best_ask_vol) = match Market_book.best_ask_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
               let (best_bid, best_bid_vol) = match Market_book.best_bid_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
               let fills_snap = List.rev !current_fills in
               current_fills := [];
               let primary_payload = (msg, best_bid, best_bid_vol, best_ask, best_ask_vol, !current_eb.algo_book.position, !current_eb.algo_book.pnl, fills_snap) in
               let st', _ = Latency_scheduler.schedule_feed !sched ~t_exch:time_ns ~seq_exch:!count primary_payload in
               sched := st';
               (match topn_before with
                | Some tb ->
                    let rec emit_newly_exposed cur_l lvl_idx =
                      match cur_l with
                      | ap1 :: as1 :: bp1 :: bs1 :: ct ->
                          if lvl_idx >= 2 && ap1 > 0 && ap1 <> msg.order.price
                             && not (is_topn_visible_list tb ap1) then begin
                            let lmsg = { event_type = Submit; direction = Sell; time_ns; order = { id = 0; price = ap1; size = as1 } } in
                            let p = (lmsg, best_bid, best_bid_vol, best_ask, best_ask_vol, !current_eb.algo_book.position, !current_eb.algo_book.pnl, []) in
                            let st2, _ = Latency_scheduler.schedule_feed !sched ~t_exch:time_ns ~seq_exch:!count p in
                            sched := st2
                          end;
                          if lvl_idx >= 2 && bp1 > 0 && bp1 <> msg.order.price
                             && not (is_topn_visible_list tb bp1) then begin
                            let lmsg = { event_type = Submit; direction = Buy; time_ns; order = { id = 0; price = bp1; size = bs1 } } in
                            let p = (lmsg, best_bid, best_bid_vol, best_ask, best_ask_vol, !current_eb.algo_book.position, !current_eb.algo_book.pnl, []) in
                            let st2, _ = Latency_scheduler.schedule_feed !sched ~t_exch:time_ns ~seq_exch:!count p in
                            sched := st2
                          end;
                          emit_newly_exposed ct (lvl_idx + 1)
                      | _ -> ()
                    in
                    emit_newly_exposed topn_after 1
                | None -> ());
               advance_pending ~up_to_ns:time_ns;
               next_wakeup_time := !next_wakeup_time + wakeup_interval;
               if !next_wakeup_time <= time_ns then next_wakeup_time := time_ns + wakeup_interval
             end
         | _ ->
             if time_ns >= !next_wakeup_time then begin
               let (best_ask, best_ask_vol) = match Market_book.best_ask_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
               let (best_bid, best_bid_vol) = match Market_book.best_bid_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
               let fills_snap = List.rev !current_fills in
               current_fills := [];
               let payload = (msg, best_bid, best_bid_vol, best_ask, best_ask_vol, !current_eb.algo_book.position, !current_eb.algo_book.pnl, fills_snap) in
               let st', _ = Latency_scheduler.schedule_feed !sched ~t_exch:time_ns ~seq_exch:!count payload in
               sched := st';
               advance_pending ~up_to_ns:time_ns;
               next_wakeup_time := !next_wakeup_time + wakeup_interval;
               if !next_wakeup_time <= time_ns then next_wakeup_time := time_ns + wakeup_interval
             end);

        (match verify_buf with
         | Some v_buf ->
             let rec try_verify () =
               if !verify_offset + 336 <= verify_size then begin
                 let target_time = Tvms.get_i64 v_buf !verify_offset in
                 let target_id = Tvms.get_i64 v_buf (!verify_offset + 8) in
                 if target_time < time_ns then begin
                   verify_offset := !verify_offset + 336;
                   try_verify ()
                 end else if target_time = time_ns && msg.order.id = target_id then begin
                   incr verified_count;
                   let actual_levels = Market_book.get_top_n_levels !current_eb.market_book 10 in
                   let rec compare_levels idx actual_list =
                     if idx >= 40 then ()
                     else
                       let expected = Tvms.get_i64 v_buf (!verify_offset + 16 + (idx * 8)) in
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
                         Printf.fprintf out_ch "%d,%d,%d,%s,%d,%d\n" time_ns msg.order.id level_num type_str expected actual
                       end;
                       let next_actual = match actual_list with _ :: tl -> tl | [] -> [] in
                       compare_levels (idx + 1) next_actual
                   in
                   compare_levels 0 actual_levels;
                   verify_offset := !verify_offset + 336
                 end
               end
             in try_verify ()
         | None -> ());

        if !count mod 100000 = 0 then Printf.printf "Processed %d messages\n%!" !count;
        count := !count + 1
      );
      offset := cur + 34
    )
  done;
  close_out out_ch;

  (* Flush any pending actions due by bucket close BEFORE capturing the final conflated snapshot *)
  (match config.feed_view, !last_conflated_msg with
   | Latency_scheduler.ConflatedL2 _, Some cmsg ->
       advance_pending ~up_to_ns:!next_wakeup_time;
       let (ba, bav) = match Market_book.best_ask_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
       let (bb, bbv) = match Market_book.best_bid_opt !current_eb.market_book with Some pv -> pv | None -> (0, 0) in
       let fills_snap = List.rev !current_fills in
       current_fills := [];
       let payload = (cmsg, bb, bbv, ba, bav, !current_eb.algo_book.position, !current_eb.algo_book.pnl, fills_snap) in
       let st', _ = Latency_scheduler.schedule_feed !sched ~t_exch:!next_wakeup_time ~seq_exch:!last_conflated_seq payload in
       sched := st';
       last_conflated_msg := None
   | _ -> ());
  advance_pending ~up_to_ns:max_int;

  (match config.audit_log with
   | Some path -> Latency_scheduler.write_audit_csv path !sched
   | None -> ());

  Printf.printf "Successfully matched %d messages completely functionally! EOF reached.\n" !count;
  print_audit_report ();
  let total_orders = Market_book.order_count !current_eb.market_book in
  Printf.printf "Final Open Orders in Market Book: %d\n" total_orders;

  let pnl = !current_eb.algo_book.pnl in
  let pos = !current_eb.algo_book.position in
  Printf.printf "=== Strategy Performance ===\n";
  Printf.printf "Final Realized PnL: %.2f USD\n" (float_of_int pnl /. 10000.0);
  Printf.printf "Final Position: %d shares\n" pos;
  Printf.printf "============================\n";

  let final_mid = get_mid_price !current_eb.market_book in

  (match config.stride_out with
   | Some out_path ->
       let organic_pnl = pnl in
       let synthetic_close_out_pnl = pos * final_mid in
       let total_pnl = organic_pnl + synthetic_close_out_pnl in
       let json = `Assoc [
         ("stride_index", `Int (match config.stride_index with Some idx -> idx | _ -> 0));
         ("organic_realized_pnl", `Int organic_pnl);
         ("synthetic_close_out_pnl", `Int synthetic_close_out_pnl);
         ("total_pnl", `Int total_pnl);
         ("total_slippage", `Int !total_slippage);
         ("final_position", `Int pos);
         ("final_mid_price", `Int final_mid)
       ] in
       let stride_ch = open_out out_path in
       output_string stride_ch (Yojson.Safe.pretty_to_string json ^ "\n");
       close_out stride_ch;
       Printf.printf "Wrote stride output metrics to %s\n" out_path
   | None -> ());

  let final_levels = Market_book.get_top_n_levels !current_eb.market_book 10 in
  let snapshot_out = open_out "data/ocaml_test_book.csv" in
  let str_levels = List.map string_of_int final_levels in
  Printf.fprintf snapshot_out "%s\n" (String.concat "," str_levels);
  close_out snapshot_out;

  let rejected_reductions = rejected_by_type.(2) + rejected_by_type.(3) + rejected_by_type.(4) in
  let quality_metrics = {
    Quality_report.feed_capability = Canonical_event.L3;
    total_messages = Int64.of_int !count;
    sequence_gaps = None;
    duplicate_messages = None;
    timestamp_anomalies = !timestamp_anomalies;
    unmatched_cancels = rejected_reductions;
    snapshot_parity_pct =
      (match config.verify_path with
       | None -> None
       | Some _ ->
           if !verified_count = 0 then Some 0.0
           else Some (100.0 *. float_of_int (!verified_count - min !discrepancies !verified_count) /. float_of_int !verified_count));
  } in
  let qr_out = open_out "data/quality_report.json" in
  output_string qr_out (Quality_report.to_json_string quality_metrics ^ "\n");
  close_out qr_out;
  Printf.printf "%s" (Quality_report.generate_summary_report quality_metrics);
  let total_rejected = Array.fold_left (+) 0 rejected_by_type in
  if total_rejected > 0 then begin
    Printf.printf "--- Rejected Messages by Event Type ---\n";
    Printf.printf "Total Rejected: %d\n" total_rejected;
    Printf.printf "  Submit (1): %d\n" rejected_by_type.(1);
    Printf.printf "  Cancel (2): %d\n" rejected_by_type.(2);
    Printf.printf "  Delete (3): %d\n" rejected_by_type.(3);
    Printf.printf "  ExecuteVisible (4): %d\n" rejected_by_type.(4);
    Printf.printf "  ExecuteHidden (5): %d\n" rejected_by_type.(5);
    Printf.printf "  CrossTrade (6): %d\n" rejected_by_type.(6);
    Printf.printf "  TradingHalt (7): %d\n" rejected_by_type.(7);
    Printf.printf "----------------------------------------\n"
  end;

  let commit_hash = resolve_commit_hash config in
  let dataset_hash = resolve_dataset_hash config config.data_path in

  let manifest = Replay_manifest.create_manifest
    ~dataset_name:config.data_path
    ~dataset_hash_sha256:dataset_hash
    ~schema_version:"1.0.0"
    ~event_count:(Int64.of_int !count)
    ~initial_timestamp_ns:0L
    ~final_timestamp_ns:(Int64.mul (Int64.of_int !count) 1000L)
    ~engine_commit_hash:commit_hash
    ()
  in
  let rm_out = open_out "data/replay_manifest.json" in
  output_string rm_out (Replay_manifest.to_json_string manifest ^ "\n");
  close_out rm_out;
  Printf.printf "%s" (Replay_manifest.generate_manifest_report manifest);

  (match sub_harness with
   | Some h -> Subprocess_harness.close h
   | None -> ());

  (match verify_fd with
   | Some v_fd ->
       Printf.printf "Verification completed. Found %d total discrepancies across %d verified snapshots.\n" !discrepancies !verified_count;
       Unix.close v_fd
   | None -> ());
  Tvms.close_mmap fd
