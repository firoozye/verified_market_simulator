open Models
open Simulator_lib

module Strategy = Mean_reversion_strategy.Make (Order_book.L3Book)

(* Same-process parallel replay: fast execution and slow-signal estimation run
   in separate OCaml 5 domains communicating via a zero-allocation Float.Array.t /
   Atomic.t 3-slot mailbox. Because both domains share the OCaml runtime, they still
   participate in stop-the-world minor GC pauses. *)

let corridor_of_slot (slot : Float.Array.t) (ts : int64) =
  {
    Slow_signal.log_w = Float.Array.unsafe_get slot 0;
    half_width_log = Float.Array.unsafe_get slot 1;
    variance = Float.Array.unsafe_get slot 2;
    timestamp_ns = ts;
    abs = Float.Array.unsafe_get slot 3;
    oi_ref = Float.Array.unsafe_get slot 4;
    oi_beta = Float.Array.unsafe_get slot 5;
    intercept_adj = Float.Array.unsafe_get slot 6;
  }

let write_corridor_to_slot (slot : Float.Array.t) (c : Slow_signal.t) =
  Float.Array.unsafe_set slot 0 c.log_w;
  Float.Array.unsafe_set slot 1 c.half_width_log;
  Float.Array.unsafe_set slot 2 c.variance;
  Float.Array.unsafe_set slot 3 c.abs;
  Float.Array.unsafe_set slot 4 c.oi_ref;
  Float.Array.unsafe_set slot 5 c.oi_beta;
  Float.Array.unsafe_set slot 6 c.intercept_adj

let run_backtest path latency_us csv_out_path_opt replay_sync =
  let recorder = match csv_out_path_opt with
    | Some csv_path -> Some (Backtest_recorder.create csv_path)
    | None -> None
  in
  let start_wall = Unix.gettimeofday () in
  let (fd, size, buf) = Tvms.mmap_file path in
  let hdr = Tvms.read_header buf size in
  let (asks, bids) = Tvms.read_initial_order_lists buf hdr in
  let initial_eb = Execution_book.initialize_from_orders_exn Execution_book.empty asks bids in
  let offset = ref hdr.initial_offset in

  let initial_mid = Backtest_utils.get_mid_price initial_eb.market_book |> float_of_int in
  let initial_corridor = {
    Slow_signal.log_w = if initial_mid > 0.0 then log initial_mid else 0.0;
    half_width_log = 0.01;
    variance = 1e-5;
    timestamp_ns = 0L;
    abs = 0.0;
    oi_ref = 0.0;
    oi_beta = 0.0;
    intercept_adj = 0.0;
  } in

  (* Pure-OCaml zero-allocation 3-slot mailbox state *)
  let slots = Array.init 3 (fun _ -> Float.Array.create 7) in
  let slot_ts = Bigarray.Array1.create Bigarray.int64 Bigarray.c_layout 3 in
  Bigarray.Array1.fill slot_ts 0L;
  write_corridor_to_slot slots.(0) initial_corridor;
  slot_ts.{0} <- initial_corridor.timestamp_ns;
  let corridor_slot = Atomic.make 0 in
  let corridor_seq = Atomic.make 0 in
  let input_arr = Float.Array.create 2 in
  Float.Array.fill input_arr 0 2 0.0;
  let input_time_ns = Atomic.make 0 in
  let trigger_seq = Atomic.make 0 in
  let run_finished = Atomic.make false in

  Affinity.pin_thread 4;
  let slow_domain = Domain.spawn (fun () ->
    Affinity.pin_thread 2;
    let rec slow_loop state prev_seq last_cum_vol =
      if Atomic.get run_finished then ()
      else
        let seq = Atomic.get trigger_seq in
        if seq <> prev_seq && (seq land 1) = 0 then begin
          let mid_price = Float.Array.unsafe_get input_arr 0 in
          let cur_cum_vol = Float.Array.unsafe_get input_arr 1 in
          let trigger_ns = Int64.of_int (Atomic.get input_time_ns) in
          let seq2 = Atomic.get trigger_seq in
          if seq2 = seq then begin
            let interval_vol = max 0.0 (cur_cum_vol -. last_cum_vol) in
            let (next_state, corr) = Strategy.calculate_slow_signal
              Strategy.default_params
              state
              ~mid_price
              ~interval_vol
            in
            let corr = { corr with Slow_signal.timestamp_ns = trigger_ns } in
            let next_slot = (Atomic.get corridor_slot + 1) mod 3 in
            write_corridor_to_slot slots.(next_slot) corr;
            slot_ts.{next_slot} <- corr.timestamp_ns;
            Atomic.set corridor_slot next_slot;
            Atomic.incr corridor_seq;
            slow_loop next_state seq cur_cum_vol
          end else
            slow_loop state prev_seq last_cum_vol
        end else begin
          Domain.cpu_relax ();
          slow_loop state prev_seq last_cum_vol
        end
    in
    slow_loop Strategy.default_state 0 0.0
  ) in

  let run_fast_loop () =
    let count = ref 0 in
    let current_eb = ref initial_eb in
    let strategy_state = ref Strategy.default_state in
    let next_slow_trigger = ref 0 in
    let slow_trigger_interval = 1_000_000_000 in
    let latency_ns = latency_us * 1000 in
    let pending_actions = ref [] in
    let total_slippage = ref 0 in
    let cumulative_vol = ref 0.0 in
    let last_corridor_seq = ref (Atomic.get corridor_seq) in
    let cached_corridor = ref initial_corridor in
    let triggers_published = ref 0 in
    let corridors_consumed = ref 0 in

    let read_corridor () =
      let seq = Atomic.get corridor_seq in
      if seq <> !last_corridor_seq then begin
        let idx = Atomic.get corridor_slot in
        let ts = slot_ts.{idx} in
        let corr = corridor_of_slot slots.(idx) ts in
        let seq2 = Atomic.get corridor_seq in
        if seq2 = seq then begin
          last_corridor_seq := seq;
          incr corridors_consumed;
          cached_corridor := corr
        end
      end;
      !cached_corridor
    in

    let publish_slow_input mid time_ns =
      if replay_sync then ignore (read_corridor ());
      let prev_cseq = !last_corridor_seq in
      Atomic.incr trigger_seq;
      Float.Array.unsafe_set input_arr 0 mid;
      Float.Array.unsafe_set input_arr 1 !cumulative_vol;
      Atomic.set input_time_ns time_ns;
      Atomic.incr trigger_seq;
      incr triggers_published;
      if replay_sync then begin
        while (ignore (read_corridor ()); !last_corridor_seq = prev_cseq) do
          Domain.cpu_relax ()
        done
      end
    in

    while !offset + Tvms.message_size <= size do
      let cur = !offset in
      let msg = Tvms.read_message_at buf cur in
      let ev_type = msg.event_type in
      let sz = msg.order.size in
      let time_ns = msg.time_ns in

      if ev_type = ExecuteVisible || ev_type = ExecuteHidden then
        cumulative_vol := !cumulative_vol +. float_of_int sz;

      Backtest_utils.deliver_pending_actions ~recorder ~time_ns ~current_eb ~pending_actions ~total_slippage;

      if !next_slow_trigger = 0 then next_slow_trigger := time_ns;

      if time_ns >= !next_slow_trigger then begin
        let best_bid = Market_book.best_bid !current_eb.market_book in
        let best_ask = Market_book.best_ask !current_eb.market_book in
        if best_bid > 0 && best_ask > 0 then begin
          let mid = (float_of_int best_bid +. float_of_int best_ask) /. 2.0 in
          publish_slow_input mid time_ns;
          next_slow_trigger := !next_slow_trigger + slow_trigger_interval
        end
      end;

      let corr = read_corridor () in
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
             let best_bid = Market_book.best_bid !current_eb.market_book in
             let best_ask = Market_book.best_ask !current_eb.market_book in
             let r = {
               Backtest_recorder.time_ns;
               event_type = "QUOTE";
               direction = "NONE";
               price = 0;
               size = 0;
               best_bid;
               best_ask;
               position = !current_eb.algo_book.position;
               pnl = Backtest_utils.get_mtm_pnl !current_eb;
               slippage = !total_slippage;
             } in
             Backtest_recorder.write_record rec_obj r
         | None -> ())
      end;

      let allow_crossed = time_ns >= 56_700_000_000_000 in
      List.iter (fun act ->
        let action_msg = match act with
          | Mm_utils.Submit (p, s, side) ->
              { event_type = Submit; direction = side; time_ns = 0; order = { id = 0; size = s; price = p } }
          | Mm_utils.Cancel oid ->
              { event_type = Cancel; direction = Buy; time_ns = 0; order = { id = oid; size = 0; price = 0 } }
          | Mm_utils.Modify (oid, s) ->
              { event_type = Submit; direction = Buy; time_ns = 0; order = { id = oid; size = s; price = 0 } }
        in
        let t_exec = time_ns + latency_ns in
        pending_actions := Backtest_utils.enqueue_non_crossed_action
          ~book:!current_eb.market_book ~allow_crossed ~t_exec action_msg !pending_actions
      ) actions;

      let mid_before = Backtest_utils.get_mid_price !current_eb.market_book in
      let (next_eb, market_fills) = Execution_book.process_new_market_message !current_eb msg in
      current_eb := next_eb;
      Backtest_utils.record_fills ~recorder ~time_ns ~side:msg.direction ~is_algo_fill:false
        ~mid_before ~eb:!current_eb ~total_slippage market_fills;

      incr count;
      offset := cur + Tvms.message_size
    done;
    (!count, !current_eb, !total_slippage, !triggers_published, !corridors_consumed)
  in

  let shutdown () =
    Atomic.set run_finished true;
    Domain.join slow_domain;
    (match recorder with
     | Some rec_obj -> Backtest_recorder.close rec_obj
     | None -> ());
    Tvms.close_mmap fd
  in

  let (count, final_eb, total_slippage, triggers_published, corridors_consumed) =
    Fun.protect ~finally:shutdown run_fast_loop
  in

  let end_wall = Unix.gettimeofday () in
  let elapsed = end_wall -. start_wall in
  let final_mid = Backtest_utils.get_mid_price final_eb.market_book in
  let pos_before = final_eb.algo_book.position in
  let pnl_before = final_eb.algo_book.pnl in
  let (final_pos, final_pnl) =
    if pos_before <> 0 then begin
      Printf.printf "[CLEANUP] Liquidating remaining %d shares at final mid-price %d\n%!" pos_before final_mid;
      (0, pnl_before + (pos_before * final_mid))
    end else
      (pos_before, pnl_before)
  in

  Printf.printf "=== Simulation Finished ===\n";
  Printf.printf "Processed Messages: %d\n" count;
  Printf.printf "Slow Triggers Published: %d, Corridors Consumed: %d (coalesced: %d)\n"
    triggers_published corridors_consumed (max 0 (triggers_published - corridors_consumed));
  Printf.printf "Final Realized PnL: %.2f USD\n" (float_of_int final_pnl /. 10000.0);
  Printf.printf "Final Position: %d shares\n" final_pos;
  Printf.printf "Total Slippage: %d ticks\n" total_slippage;
  Printf.printf "Elapsed Time: %.2f seconds\n" elapsed;
  Printf.printf "Throughput: %.2f msg/sec\n" (float_of_int count /. elapsed)

let () =
  let argc = Array.length Sys.argv in
  if argc < 2 then
    Printf.printf "Usage: %s <tvms_file> [-latency-us <us>] [-csv-out <csv_path>] [--replay-sync]\n" Sys.argv.(0)
  else
    let path = Sys.argv.(1) in
    let latency_us = ref 5 in
    let csv_out = ref None in
    let replay_sync = ref false in
    let i = ref 2 in
    while !i < argc do
      if Sys.argv.(!i) = "-latency-us" && !i + 1 < argc then begin
        latency_us := int_of_string Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "-csv-out" && !i + 1 < argc then begin
        csv_out := Some Sys.argv.(!i + 1);
        i := !i + 2
      end else if Sys.argv.(!i) = "--replay-sync" || Sys.argv.(!i) = "-replay-sync" then begin
        replay_sync := true;
        i := !i + 1
      end else
        i := !i + 1
    done;
    run_backtest path !latency_us !csv_out !replay_sync
