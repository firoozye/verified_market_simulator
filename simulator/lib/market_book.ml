open Models

module OrderMap = Map.Make(OrderId)
module PriceMap = Map.Make(Price)

type order_queue = (OrderId.t * int64) list

type price_level = {
  total_volume : int64;
  queue_rev : order_queue;
}

type t = {
  orders : order OrderMap.t;
  bids : price_level PriceMap.t;
  asks : price_level PriceMap.t;
}

let empty = {
  orders = OrderMap.empty;
  bids = PriceMap.empty;
  asks = PriceMap.empty;
}

let get_next_queue_position book price dir =
  let map = match dir with Sell -> book.asks | Buy -> book.bids in
  match PriceMap.find_opt price map with
  | None -> 0L
  | Some l -> l.total_volume

let process_new_order book msg =
  let new_order = msg.order in
  let new_orders = OrderMap.add msg.order.id new_order book.orders in

  let update_level price size oid map =
    let level =
      match PriceMap.find_opt price map with
      | Some l ->
          { total_volume = Int64.add l.total_volume size;
            queue_rev = (oid, l.total_volume) :: l.queue_rev }
      | None ->
          { total_volume = size;
            queue_rev = [(oid, 0L)] }
    in
    PriceMap.add price level map
  in

  match msg.direction with
  | Sell -> { book with orders = new_orders; asks = update_level msg.order.price msg.order.size msg.order.id book.asks }
  | Buy -> { book with orders = new_orders; bids = update_level msg.order.price msg.order.size msg.order.id book.bids }

let apply_queue_reduction oid remove_qty old_level is_full_remove =
  let queue = List.rev old_level.queue_rev in
  let rec filter_and_shift acc delta start_pos = function
    | [] -> (acc, delta, start_pos)
    | (q_oid, q_pos) :: rest ->
        if q_oid = oid then
          let next_delta = Int64.neg remove_qty in
          let next_acc = if is_full_remove then acc else (q_oid, q_pos) :: acc in
          filter_and_shift next_acc next_delta q_pos rest
        else
          filter_and_shift ((q_oid, Int64.add q_pos delta) :: acc) delta start_pos rest
  in
  let (new_queue_rev, delta, start_pos) = filter_and_shift [] 0L 0L queue in
  let new_total_volume = Int64.sub old_level.total_volume remove_qty in
  ( { total_volume = new_total_volume; queue_rev = new_queue_rev }, delta, start_pos )

let get_target_order_details book msg =
  match OrderMap.find_opt msg.order.id book.orders with
  | Some target_order ->
      let is_full_remove = (msg.event_type = Delete) || (msg.order.size >= target_order.size) in
      (Some msg.order.id, min msg.order.size target_order.size, is_full_remove)
  | None ->
      let anon_id = Int64.neg msg.order.price in
      match OrderMap.find_opt anon_id book.orders with
      | Some target_order ->
          let is_full_remove = target_order.size <= msg.order.size in
          (Some anon_id, min msg.order.size target_order.size, is_full_remove)
      | None -> (None, 0L, false)

let reduce_liquidity book msg =
  let target_order_id_opt, remove_qty, is_full_remove =
    if msg.event_type = ExecuteHidden then (None, 0L, false)
    else get_target_order_details book msg
  in
  match target_order_id_opt with
  | None ->
      let visible_level_opt =
        match msg.direction with
        | Sell -> PriceMap.find_opt msg.order.price book.asks
        | Buy -> PriceMap.find_opt msg.order.price book.bids
      in
      let total_visible_size = match visible_level_opt with Some l -> l.total_volume | None -> 0L in
      (book, { side = msg.direction; price = msg.order.price; delta = Int64.neg msg.order.size; start_queue_position = total_visible_size })
  | Some target_order_id ->
      let target_order = OrderMap.find target_order_id book.orders in
      let new_orders =
        if is_full_remove then OrderMap.remove target_order_id book.orders
        else OrderMap.add target_order_id { target_order with size = Int64.sub target_order.size remove_qty } book.orders
      in

      let update_side map =
        let old_level = PriceMap.find target_order.price map in
        let (new_level, delta, start_pos) = apply_queue_reduction target_order_id remove_qty old_level is_full_remove in
        let new_map =
          if new_level.total_volume > 0L then PriceMap.add target_order.price new_level map
          else PriceMap.remove target_order.price map
        in
        (new_map, delta, start_pos)
      in

      match msg.direction with
      | Sell ->
          let (new_asks, delta, start_pos) = update_side book.asks in
          ({ orders = new_orders; bids = book.bids; asks = new_asks },
           { side = Sell; price = target_order.price; delta; start_queue_position = start_pos })
      | Buy ->
          let (new_bids, delta, start_pos) = update_side book.bids in
          ({ orders = new_orders; bids = new_bids; asks = book.asks },
           { side = Buy; price = target_order.price; delta; start_queue_position = start_pos })

let process_message book msg =
  match msg.event_type with
  | Submit -> (process_new_order book msg, { side = msg.direction; price = msg.order.price; delta = 0L; start_queue_position = 0L })
  | Cancel | Delete | ExecuteVisible -> reduce_liquidity book msg
  | ExecuteHidden -> reduce_liquidity book msg
  | _ -> (book, { side = msg.direction; price = 0L; delta = 0L; start_queue_position = 0L })
