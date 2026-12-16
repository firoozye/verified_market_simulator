let calculate_stride_bounds first_time last_time stride_idx stride_cnt warmup_seconds =
  let first_time = Int64.of_int first_time in
  let last_time = Int64.of_int last_time in
  let stride_cnt = Int64.of_int stride_cnt in
  let stride_idx = Int64.of_int stride_idx in
  let total_dur = Int64.sub last_time first_time in
  let stride_len = Int64.div total_dur stride_cnt in
  let start_t = Int64.add first_time (Int64.mul (Int64.sub stride_idx Int64.one) stride_len) in
  let end_t = Int64.add start_t stride_len in
  let warmup_t = Int64.sub start_t (Int64.mul (Int64.of_int warmup_seconds) 1_000_000_000L) in
  (Int64.to_int warmup_t, Int64.to_int start_t, Int64.to_int end_t)

let pack_state_bin event_type_int direction_int time_ns id size price best_bid best_bid_vol best_ask best_ask_vol position pnl =
  let buf = Bytes.create 82 in
  Bytes.set_uint8 buf 0 event_type_int;
  Bytes.set_int8 buf 1 direction_int;
  Bytes.set_int64_le buf 2 (Int64.of_int time_ns);
  Bytes.set_int64_le buf 10 (Int64.of_int id);
  Bytes.set_int64_le buf 18 (Int64.of_int size);
  Bytes.set_int64_le buf 26 (Int64.of_int price);
  Bytes.set_int64_le buf 34 (Int64.of_int best_bid);
  Bytes.set_int64_le buf 42 (Int64.of_int best_bid_vol);
  Bytes.set_int64_le buf 50 (Int64.of_int best_ask);
  Bytes.set_int64_le buf 58 (Int64.of_int best_ask_vol);
  Bytes.set_int64_le buf 66 (Int64.of_int position);
  Bytes.set_int64_le buf 74 (Int64.of_int pnl);
  buf

let pack_fill_bin is_fully_filled order_id filled_size price =
  let buf = Bytes.create 25 in
  Bytes.set_uint8 buf 0 (if is_fully_filled then 1 else 0);
  Bytes.set_int64_le buf 1 (Int64.of_int order_id);
  Bytes.set_int64_le buf 9 (Int64.of_int filled_size);
  Bytes.set_int64_le buf 17 (Int64.of_int price);
  buf

let get_mid_price (book : Market_book.t) : int =
  let best_ask = Market_book.best_ask book in
  let best_bid = Market_book.best_bid book in
  if best_ask > 0 && best_bid > 0 then (best_ask + best_bid) / 2
  else if best_ask > 0 then best_ask
  else 0

let get_mtm_pnl (eb : Execution_book.t) : float =
  let cash = eb.Execution_book.algo_book.pnl in
  let pos = eb.Execution_book.algo_book.position in
  let mid = get_mid_price eb.Execution_book.market_book in
  float_of_int (cash + (pos * mid)) /. 10000.0

let record_fills
    ~recorder
    ~time_ns
    ~side
    ~is_algo_fill
    ~mid_before
    ~(eb : Execution_book.t)
    ~total_slippage
    (fills : Algo_book.executed_order_report list) =
  let side_sign =
    if is_algo_fill then (if side = Models.Buy then 1 else -1)
    else (if side = Models.Buy then -1 else 1)
  in
  let dir_str =
    if is_algo_fill then (if side = Models.Buy then "BUY" else "SELL")
    else (if side = Models.Buy then "SELL" else "BUY")
  in
  List.iter (fun (report : Algo_book.executed_order_report) ->
    let slippage = side_sign * (report.price - mid_before) in
    total_slippage := !total_slippage + (slippage * report.filled_size);
    match recorder with
    | Some rec_obj ->
        let best_bid = Market_book.best_bid eb.market_book in
        let best_ask = Market_book.best_ask eb.market_book in
        let r = {
          Backtest_recorder.time_ns;
          event_type = "FILL";
          direction = dir_str;
          price = report.price;
          size = report.filled_size;
          best_bid;
          best_ask;
          position = eb.algo_book.position;
          pnl = get_mtm_pnl eb;
          slippage = !total_slippage;
        } in
        Backtest_recorder.write_record rec_obj r
    | None -> ()
  ) fills

let rec deliver_pending_actions_loop
    ~drain_all
    ~recorder
    ~time_ns
    ~(current_eb : Execution_book.t ref)
    ~(pending_actions : (int * Models.message) list ref)
    ~total_slippage =
  match !pending_actions with
  | (t_exec, action) :: rest when drain_all || t_exec <= time_ns ->
      let mid_before = get_mid_price !current_eb.market_book in
      let (new_eb, algo_fills) = Execution_book.process_new_algo_message !current_eb action in
      current_eb := new_eb;
      record_fills ~recorder ~time_ns ~side:action.direction ~is_algo_fill:true
        ~mid_before ~eb:!current_eb ~total_slippage algo_fills;
      pending_actions := rest;
      deliver_pending_actions_loop ~drain_all ~recorder ~time_ns ~current_eb ~pending_actions ~total_slippage
  | _ -> ()

let deliver_pending_actions
    ~recorder
    ~time_ns
    ~current_eb
    ~pending_actions
    ~total_slippage =
  deliver_pending_actions_loop ~drain_all:false ~recorder ~time_ns ~current_eb ~pending_actions ~total_slippage

let deliver_all_pending_actions
    ~recorder
    ~time_ns
    ~current_eb
    ~pending_actions
    ~total_slippage =
  deliver_pending_actions_loop ~drain_all:true ~recorder ~time_ns ~current_eb ~pending_actions ~total_slippage

let is_crossed_submission (book : Market_book.t) (msg : Models.message) =
  match msg.Models.event_type with
  | Models.Submit ->
      let best_bid = Market_book.best_bid book in
      let best_ask = Market_book.best_ask book in
      (msg.direction = Models.Buy && best_ask > 0 && msg.order.price >= best_ask) ||
      (msg.direction = Models.Sell && best_bid > 0 && msg.order.price <= best_bid)
  | _ -> false

let enqueue_non_crossed_action ~book ~allow_crossed ~t_exec action_msg pending =
  if not allow_crossed && is_crossed_submission book action_msg then pending
  else List.sort (fun (t1, _) (t2, _) -> compare t1 t2) ((t_exec, action_msg) :: pending)
