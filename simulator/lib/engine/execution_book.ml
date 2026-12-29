open Models

module OrderMap = Models.OrderMap
module PriceMap = Models.PriceMap

type t = {
  algo_book : Algo_book.t;
  market_book : Market_book.t;
  consumed_order_volume : Size.t OrderMap.t;
}

let empty = {
  algo_book = Algo_book.empty;
  market_book = Market_book.empty;
  consumed_order_volume = OrderMap.empty;
}

let initialize_from_orders eb (asks : order list) (bids : order list) : (t, Models.order) result =
  match Market_book.safe_initialize_from_orders eb.market_book ~asks ~bids with
  | Ok market_book -> Ok { eb with market_book }
  | Error _ as err -> err

let initialize_from_snapshot = initialize_from_orders

let initialize_from_orders_exn eb asks bids =
  match initialize_from_orders eb asks bids with
  | Ok res -> res
  | Error { Models.id; price; size } ->
      invalid_arg (Printf.sprintf "Invalid or duplicate initial order: id=%d price=%d size=%d" id price size)

let safe_process_new_market_message eb msg =
  let (new_market_book, queue_delta, accepted) = Market_book.safe_process_message eb.market_book msg in
  if not accepted then (eb, [], false)
  else
    match msg.event_type with
    | Submit ->
        ({ eb with market_book = new_market_book }, [], true)
    | Cancel | Delete ->
        let new_algo_book = Algo_book.apply_queue_position_delta eb.algo_book queue_delta in
        ({ eb with market_book = new_market_book; algo_book = new_algo_book }, [], true)
    | ExecuteVisible ->
        let (new_algo_book, fills) = Algo_book.match_with_market_execution eb.algo_book queue_delta in
        ({ eb with market_book = new_market_book; algo_book = new_algo_book }, fills, true)
    | ExecuteHidden ->
        ({ eb with market_book = new_market_book }, [], true)
    | _ -> (eb, [], true)

let process_new_market_message eb msg =
  let (new_eb, fills, _) = safe_process_new_market_message eb msg in
  (new_eb, fills)



let process_new_algo_submit_order eb msg =
  let remaining_size = ref msg.order.size in
  let total_filled_so_far = ref 0 in
  let fills = ref [] in
  let new_consumed = ref eb.consumed_order_volume in
  let new_pnl = ref eb.algo_book.pnl in
  let new_pos = ref eb.algo_book.position in

  let match_against_level ~price =
    let side = if msg.direction = Buy then Sell else Buy in
    Market_book.iter_level_order_ids eb.market_book side price (fun order_id_int ->
      if !remaining_size > 0 then
        match Market_book.find_order eb.market_book order_id_int with
        | None -> ()
        | Some real_order ->
            let consumed_qty = match OrderMap.find_opt order_id_int !new_consumed with Some x -> x | None -> 0 in
            let available_qty = max 0 (real_order.size - consumed_qty) in
            let fill_qty = min !remaining_size available_qty in
            if fill_qty > 0 then begin
              total_filled_so_far := !total_filled_so_far + fill_qty;
              remaining_size := !remaining_size - fill_qty;
              new_consumed := OrderMap.add order_id_int (consumed_qty + fill_qty) !new_consumed;
              
              let (pos_delta, pnl_delta) = match msg.direction with
                | Buy -> (fill_qty, ~-fill_qty * real_order.price)
                | Sell -> (~-fill_qty, fill_qty * real_order.price)
              in
              new_pos := !new_pos + pos_delta;
              new_pnl := !new_pnl + pnl_delta;

              let is_filled = !total_filled_so_far = msg.order.size in
              let report = Algo_book.{
                order_id = msg.order.id;
                price = real_order.price;
                filled_size = fill_qty;
                cummulated_filled_size = !total_filled_so_far;
                is_fully_filled = is_filled;
              } in
              fills := report :: !fills
            end
    )
  in

  (if msg.direction = Buy then
    Market_book.iter_ask_levels_up_to eb.market_book ~max_price:msg.order.price (fun ~price ->
      if !remaining_size > 0 then match_against_level ~price)
  else
    Market_book.iter_bid_levels_down_to eb.market_book ~min_price:msg.order.price (fun ~price ->
      if !remaining_size > 0 then match_against_level ~price));

  let new_algo_book = ref { eb.algo_book with pnl = !new_pnl; position = !new_pos } in
  if !remaining_size > 0 then begin
    let remainder_msg = { msg with order = { msg.order with size = !remaining_size } } in
    let queue_position = Market_book.get_next_queue_position eb.market_book remainder_msg.order.price remainder_msg.direction in
    new_algo_book := Algo_book.add_new_message !new_algo_book remainder_msg queue_position
  end;

  ({ algo_book = !new_algo_book; market_book = eb.market_book; consumed_order_volume = !new_consumed }, List.rev !fills)

let algo_order_remaining eb order_id =
  Algo_book.find_order_remaining eb.algo_book order_id

let algo_order_remaining_at eb ~order_id ~direction ~price =
  Algo_book.find_order_at eb.algo_book ~order_id ~direction ~price

let algo_resting_order_count eb =
  Algo_book.resting_order_count eb.algo_book

type algo_action_outcome =
  | AlgoApplied of { filled_qty : int; resting_added : int; cancelled_qty : int }
  | AlgoNoOp
  | AlgoUnsupportedEvent

let process_new_algo_message eb msg =
  match msg.event_type with
  | Submit ->
      if msg.order.size <= 0 || algo_order_remaining eb msg.order.id <> None then (eb, [])
      else process_new_algo_submit_order eb msg
  | Cancel ->
      if msg.order.size <= 0 then (eb, [])
      else
        let new_algo_book = Algo_book.cancel_order eb.algo_book msg in
        ({ eb with algo_book = new_algo_book }, [])
  | Delete ->
      let new_algo_book = Algo_book.delete_order eb.algo_book msg in
      ({ eb with algo_book = new_algo_book }, [])
  | _ -> (eb, [])

let process_new_algo_message_with_outcome eb msg =
  match msg.event_type with
  | Submit ->
      if msg.order.size <= 0 || algo_order_remaining eb msg.order.id <> None then
        (eb, [], AlgoNoOp)
      else
        let rem_before = algo_order_remaining eb msg.order.id in
        let (eb', fills) = process_new_algo_submit_order eb msg in
        let filled_qty = List.fold_left (fun acc (r : Algo_book.executed_order_report) -> acc + r.filled_size) 0 fills in
        let rem_after = algo_order_remaining eb' msg.order.id in
        let resting_added =
          match rem_before, rem_after with
          | None, Some a -> a
          | Some b, Some a when a > b -> a - b
          | _ -> 0
        in
        let outcome =
          if filled_qty > 0 || resting_added > 0 then
            AlgoApplied { filled_qty; resting_added; cancelled_qty = 0 }
          else AlgoNoOp
        in
        (eb', fills, outcome)
  | Cancel ->
      if msg.order.size <= 0 then (eb, [], AlgoNoOp)
      else
        let rem_before = algo_order_remaining_at eb ~order_id:msg.order.id ~direction:msg.direction ~price:msg.order.price in
        let new_algo_book = Algo_book.cancel_order eb.algo_book msg in
        let eb' = { eb with algo_book = new_algo_book } in
        let rem_after = algo_order_remaining_at eb' ~order_id:msg.order.id ~direction:msg.direction ~price:msg.order.price in
        let cancelled_qty =
          match rem_before, rem_after with
          | Some b, Some a -> max 0 (b - a)
          | Some b, None -> b
          | None, _ -> 0
        in
        let outcome = if cancelled_qty > 0 then AlgoApplied { filled_qty = 0; resting_added = 0; cancelled_qty } else AlgoNoOp in
        (eb', [], outcome)
  | Delete ->
      let rem_before = algo_order_remaining_at eb ~order_id:msg.order.id ~direction:msg.direction ~price:msg.order.price in
      let new_algo_book = Algo_book.delete_order eb.algo_book msg in
      let eb' = { eb with algo_book = new_algo_book } in
      let rem_after = algo_order_remaining_at eb' ~order_id:msg.order.id ~direction:msg.direction ~price:msg.order.price in
      let cancelled_qty = match rem_before, rem_after with Some b, None -> b | Some b, Some a -> max 0 (b - a) | None, _ -> 0 in
      let outcome = if cancelled_qty > 0 then AlgoApplied { filled_qty = 0; resting_added = 0; cancelled_qty } else AlgoNoOp in
      (eb', [], outcome)
  | _ -> (eb, [], AlgoUnsupportedEvent)
