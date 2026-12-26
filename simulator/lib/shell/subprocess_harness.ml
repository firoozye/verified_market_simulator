open Models

type t = {
  ic : in_channel;
  oc : out_channel;
  latency_ns : int;
}

let init cmd latency_us =
  let (ic, oc) = Unix.open_process cmd in
  { ic; oc; latency_ns = latency_us * 1000 }

let write_state t time_ns msg best_bid best_bid_vol best_ask best_ask_vol position pnl =
  let int_of_event_type = function
    | Submit -> 1
    | Cancel -> 2
    | Delete -> 3
    | ExecuteVisible -> 4
    | ExecuteHidden -> 5
    | CrossTrade -> 6
    | TradingHalt -> 7
    | _ -> 0
  in
  let int_of_side = function
    | Buy -> 1
    | Sell -> -1
  in
  let buf = Backtest_utils.pack_state_bin
    (int_of_event_type msg.event_type)
    (int_of_side msg.direction)
    time_ns
    msg.order.id
    msg.order.size
    msg.order.price
    best_bid
    best_bid_vol
    best_ask
    best_ask_vol
    position
    pnl
  in
  output_bytes t.oc buf;
  flush t.oc

let write_projected_state t t_obs view msg best_bid best_bid_vol best_ask best_ask_vol position pnl =
  let projected_msg =
    match view with
    | Latency_scheduler.L3 -> msg
    | Latency_scheduler.EventL2 | Latency_scheduler.TopNL2 _ ->
        { msg with order = { msg.order with id = 0 } }
    | Latency_scheduler.ConflatedL2 _ ->
        {
          event_type = CrossTrade;
          direction = Buy;
          time_ns = t_obs;
          order = { id = 0; size = 0; price = 0 };
        }
  in
  write_state t t_obs projected_msg best_bid best_bid_vol best_ask best_ask_vol position pnl

let write_fills t fills =
  let num_fills = List.length fills in
  let count_buf = Bytes.create 4 in
  Bytes.set_int32_le count_buf 0 (Int32.of_int num_fills);
  output_bytes t.oc count_buf;
  List.iter (fun (report : Algo_book.executed_order_report) ->
    let buf = Backtest_utils.pack_fill_bin report.is_fully_filled report.order_id report.filled_size report.price in
    output_bytes t.oc buf
  ) fills;
  flush t.oc

let read_actions t time_ns =
  let int_of_int64_safe (v : int64) : int =
    let min_int_64 = Int64.of_int min_int in
    let max_int_64 = Int64.of_int max_int in
    if v < min_int_64 || v > max_int_64 then
      failwith "LOBSTER value overflowed OCaml 63-bit native int"
    else
      Int64.to_int v
  in
  let read_int32_le_chan ic =
    let buf = Bytes.create 4 in
    really_input ic buf 0 4;
    Bytes.get_int32_le buf 0 |> Int32.to_int
  in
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
  in
  try
    let num_actions = read_int32_le_chan t.ic in
    let rec read_loop acc count =
      if count = 0 then List.rev acc
      else
        let action = read_action_chan t.ic in
        read_loop (action :: acc) (count - 1)
    in
    let actions = read_loop [] num_actions in
    List.map (fun action -> (time_ns + t.latency_ns, action)) actions
  with End_of_file -> []

let close t =
  ignore (Unix.close_process (t.ic, t.oc))
