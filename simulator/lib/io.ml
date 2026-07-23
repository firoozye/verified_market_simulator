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
  let price = member "price" json |> to_int |> Int64.of_int in
  let size = member "size" json |> to_int |> Int64.of_int in
  let order_id = member "order_id" json |> to_int |> Int64.of_int in
  {
    event_type;
    direction;
    time_ns = 0L;
    order = { id = order_id; size; price };
  }

let parse_actions_json_line line =
  let json = Yojson.Safe.from_string line in
  let open Yojson.Safe.Util in
  convert_each parse_action_json json

let serialize_fill_report (r: Algo_book.executed_order_report) =
  `Assoc [
    ("order_id", `Int (Int64.to_int r.order_id));
    ("filled_size", `Int (Int64.to_int r.filled_size));
    ("cummulated_filled_size", `Int (Int64.to_int r.cummulated_filled_size));
    ("is_fully_filled", `Bool r.is_fully_filled);
  ]

let serialize_market_state (eb: Execution_book.t) time_ns fills =
  let map_level p level =
    `List [`Int p; `Int level.Extracted_proofs.Market_book_extracted.total_volume]
  in
  
  let rec get_top_asks n map acc =
    if n = 0 then List.rev acc
    else match Market_book.get_min_elt map with
    | None -> List.rev acc
    | Some (p, l) -> get_top_asks (n - 1) (Extracted_proofs.Market_book_extracted.PriceMap.remove p map) ((p, l) :: acc)
  in
  let rec get_top_bids n map acc =
    if n = 0 then List.rev acc
    else match Market_book.get_max_elt map with
    | None -> List.rev acc
    | Some (p, l) -> get_top_bids (n - 1) (Extracted_proofs.Market_book_extracted.PriceMap.remove p map) ((p, l) :: acc)
  in
  
  let asks_json = get_top_asks 10 eb.market_book.asks [] |> List.map (fun (p, l) -> map_level p l) in
  let bids_json = get_top_bids 10 eb.market_book.bids [] |> List.map (fun (p, l) -> map_level p l) in
  
  let map_algo_queue (p, (q: Algo_book.algo_order_queue)) =
    let total_remaining = List.fold_left (fun acc (o: Algo_book.algo_order) -> Int64.add acc (Int64.sub o.Algo_book.size o.Algo_book.filled_size)) 0L q in
    `List [`Int (Int64.to_int p); `Int (Int64.to_int total_remaining)]
  in
  
  let algo_asks_json = Algo_book.PriceMap.bindings eb.algo_book.asks |> List.map map_algo_queue in
  let algo_bids_json = Algo_book.PriceMap.bindings eb.algo_book.bids |> List.rev |> List.map map_algo_queue in
  
  let json = `Assoc [
    ("time_ns", `Int (Int64.to_int time_ns));
    ("market_state", `Assoc [
      ("asks", `List asks_json);
      ("bids", `List bids_json);
    ]);
    ("algo_state", `Assoc [
      ("asks", `List algo_asks_json);
      ("bids", `List algo_bids_json);
      ("position", `Int (Int64.to_int eb.algo_book.position));
      ("pnl", `Int (Int64.to_int eb.algo_book.pnl));
    ]);
    ("fills", `List (List.map serialize_fill_report fills));
  ] in
  Yojson.Safe.to_string json
