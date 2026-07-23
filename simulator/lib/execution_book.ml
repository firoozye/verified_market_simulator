open Models

module OrderMap = Market_book.OrderMap
module PriceMap = Market_book.PriceMap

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

let initialize_from_snapshot eb (asks : order list) (bids : order list) =
  let rec inject_asks mb = function
    | [] -> mb
    | ({ Models.price = price; size = size; _ } : Models.order) :: rest ->
        if price = 9999999999L then inject_asks mb rest
        else
          let msg = { event_type = Submit; direction = Sell; time_ns = 0L; order = { id = Int64.neg price; size = size; price = price } } in
          let (new_mb, _) = Market_book.process_message mb msg in
          inject_asks new_mb rest
  in
  let rec inject_bids mb = function
    | [] -> mb
    | ({ Models.price = price; size = size; _ } : Models.order) :: rest ->
        if price = -9999999999L then inject_bids mb rest
        else
          let msg = { event_type = Submit; direction = Buy; time_ns = 0L; order = { id = Int64.neg price; size = size; price = price } } in
          let (new_mb, _) = Market_book.process_message mb msg in
          inject_bids new_mb rest
  in
  let mb_asks = inject_asks eb.market_book asks in
  let mb_bids = inject_bids mb_asks bids in
  { eb with market_book = mb_bids }

let process_new_market_message eb msg =
  let (new_market_book, queue_delta) = Market_book.process_message eb.market_book msg in
  match msg.event_type with
  | Submit ->
      ({ eb with market_book = new_market_book }, [])
  | Cancel | Delete ->
      let new_algo_book = Algo_book.apply_queue_position_delta eb.algo_book queue_delta in
      ({ eb with market_book = new_market_book; algo_book = new_algo_book }, [])
  | ExecuteVisible | ExecuteHidden ->
      let executed_size = if queue_delta.start_queue_position = -1L then 0L else msg.order.size in
      let historical_exec = Algo_book.{
        direction = msg.direction;
        price = msg.order.price;
        executed_size = executed_size;
        queue_position = max 0L queue_delta.start_queue_position;
      } in
      let (new_algo_book, fills) = Algo_book.match_with_market_execution eb.algo_book historical_exec in
      let new_algo_book2 = Algo_book.apply_queue_position_delta new_algo_book queue_delta in
      ({ eb with market_book = new_market_book; algo_book = new_algo_book2 }, fills)
  | _ -> (eb, [])

let process_new_algo_submit_order eb msg =
  let remaining_size = ref msg.order.size in
  let total_filled_so_far = ref 0L in
  let fills = ref [] in
  let new_consumed = ref eb.consumed_order_volume in
  let new_pnl = ref eb.algo_book.pnl in
  let new_pos = ref eb.algo_book.position in

  let match_against_queue _price queue_rev =
    let queue = List.rev queue_rev in
    List.iter (fun (order_id_int, _) ->
      if !remaining_size > 0L then
        match OrderMap.find order_id_int eb.market_book.orders with
        | None -> ()
        | Some real_order ->
            let consumed_qty = match OrderMap.find order_id_int !new_consumed with Some x -> x | None -> 0L in
            let available_qty = max 0L (Int64.sub (Int64.of_int real_order.size) consumed_qty) in
            let fill_qty = min !remaining_size available_qty in
            if fill_qty > 0L then begin
              total_filled_so_far := Int64.add !total_filled_so_far fill_qty;
              remaining_size := Int64.sub !remaining_size fill_qty;
              new_consumed := OrderMap.add order_id_int (Int64.add consumed_qty fill_qty) !new_consumed;
              
              let (pos_delta, pnl_delta) = match msg.direction with
                | Buy -> (fill_qty, Int64.mul (Int64.neg fill_qty) (Int64.of_int real_order.price))
                | Sell -> (Int64.neg fill_qty, Int64.mul fill_qty (Int64.of_int real_order.price))
              in
              new_pos := Int64.add !new_pos pos_delta;
              new_pnl := Int64.add !new_pnl pnl_delta;

              let is_filled = !total_filled_so_far = msg.order.size in
              let report = Algo_book.{
                order_id = msg.order.id;
                filled_size = fill_qty;
                cummulated_filled_size = !total_filled_so_far;
                is_fully_filled = is_filled;
              } in
              fills := report :: !fills
            end
    ) queue
  in

  (if msg.direction = Buy then
    let rec match_loop map =
      if !remaining_size <= 0L then ()
      else match Market_book.get_min_elt map with
      | None -> ()
      | Some (price, level) ->
          if msg.order.price >= (Int64.of_int price) then begin
            match_against_queue price level.Extracted_proofs.Market_book_extracted.queue_rev;
            match_loop (PriceMap.remove price map)
          end
    in match_loop eb.market_book.asks
  else
    let rec match_loop map =
      if !remaining_size <= 0L then ()
      else match Market_book.get_max_elt map with
      | None -> ()
      | Some (price, level) ->
          if msg.order.price <= (Int64.of_int price) then begin
            match_against_queue price level.Extracted_proofs.Market_book_extracted.queue_rev;
            match_loop (PriceMap.remove price map)
          end
    in match_loop eb.market_book.bids);

  let new_algo_book = ref { eb.algo_book with pnl = !new_pnl; position = !new_pos } in
  if !remaining_size > 0L then begin
    let remainder_msg = { msg with order = { msg.order with size = !remaining_size } } in
    let queue_position = Market_book.get_next_queue_position eb.market_book remainder_msg.order.price remainder_msg.direction in
    new_algo_book := Algo_book.add_new_message !new_algo_book remainder_msg queue_position
  end;

  ({ algo_book = !new_algo_book; market_book = eb.market_book; consumed_order_volume = !new_consumed }, List.rev !fills)

let process_new_algo_message eb msg =
  match msg.event_type with
  | Submit -> process_new_algo_submit_order eb msg
  | Cancel ->
      let new_algo_book = Algo_book.cancel_order eb.algo_book msg in
      ({ eb with algo_book = new_algo_book }, [])
  | Delete ->
      let new_algo_book = Algo_book.delete_order eb.algo_book msg in
      ({ eb with algo_book = new_algo_book }, [])
  | _ -> (eb, [])
