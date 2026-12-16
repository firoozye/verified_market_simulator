open Models

let parse_action_json json =
  let open Yojson.Safe.Util in
  let action_str = member "action" json |> to_string in
  let event_type = match action_str with
    | "SUBMIT" -> Submit
    | "CANCEL" -> Cancel
    | "DELETE" -> Delete
    | _ -> failwith ("Unknown action " ^ action_str)
  in
  let dir_str = member "direction" json |> to_string in
  let direction = match dir_str with
    | "BUY" -> Buy
    | "SELL" -> Sell
    | _ -> failwith ("Unknown direction " ^ dir_str)
  in
  let price = member "price" json |> to_int in
  let size = member "size" json |> to_int in
  let order_id = member "order_id" json |> to_int in
  {
    event_type;
    direction;
    time_ns = 0;
    order = { id = order_id; size; price };
  }

let parse_actions_json_line line =
  let json = Yojson.Safe.from_string line in
  let open Yojson.Safe.Util in
  convert_each parse_action_json json

let serialize_fill_report (r: Algo_book.executed_order_report) =
  `Assoc [
    ("order_id", `Int r.order_id);
    ("filled_size", `Int r.filled_size);
    ("cummulated_filled_size", `Int r.cummulated_filled_size);
    ("is_fully_filled", `Bool r.is_fully_filled);
  ]

let serialize_market_state (eb: Execution_book.t) time_ns fills =
  let levels = Market_book.get_top_n_levels eb.market_book 10 in
  let rec extract_levels acc_asks acc_bids = function
    | ap :: asz :: bp :: bsz :: rest ->
        let new_asks = if ap > 0 && asz > 0 then `List [`Int ap; `Int asz] :: acc_asks else acc_asks in
        let new_bids = if bp > 0 && bsz > 0 then `List [`Int bp; `Int bsz] :: acc_bids else acc_bids in
        extract_levels new_asks new_bids rest
    | _ -> (List.rev acc_asks, List.rev acc_bids)
  in
  let (asks_json, bids_json) = extract_levels [] [] levels in
  
  let map_algo_queue (p, (q: Algo_book.algo_order_queue)) =
    let total_remaining = List.fold_left (fun acc (o: Algo_book.algo_order) -> acc + (o.Algo_book.size - o.Algo_book.filled_size)) 0 q in
    `List [`Int p; `Int total_remaining]
  in
  
  let algo_asks_json = Algo_book.PriceMap.bindings eb.algo_book.asks |> List.map map_algo_queue in
  let algo_bids_json = Algo_book.PriceMap.bindings eb.algo_book.bids |> List.rev |> List.map map_algo_queue in
  
  let json = `Assoc [
    ("time_ns", `Int time_ns);
    ("market_state", `Assoc [
      ("asks", `List asks_json);
      ("bids", `List bids_json);
    ]);
    ("algo_state", `Assoc [
      ("asks", `List algo_asks_json);
      ("bids", `List algo_bids_json);
      ("position", `Int eb.algo_book.position);
      ("pnl", `Int eb.algo_book.pnl);
    ]);
    ("fills", `List (List.map serialize_fill_report fills));
  ] in
  Yojson.Safe.to_string json
