module OrderId = Int
module Price = Int
module Size = Int

type side = Buy | Sell

type event_type =
  | Unknown
  | Submit
  | Cancel
  | Delete
  | ExecuteVisible
  | ExecuteHidden
  | CrossTrade
  | TradingHalt

let event_type_of_int = function
  | 1 -> Submit
  | 2 -> Cancel
  | 3 -> Delete
  | 4 -> ExecuteVisible
  | 5 -> ExecuteHidden
  | 6 -> CrossTrade
  | 7 -> TradingHalt
  | _ -> Unknown

let side_of_int = function
  | 1 -> Buy
  | -1 -> Sell
  | _ -> Buy

type order = {
  id : OrderId.t;
  size : Size.t;
  price : Price.t;
}

type message = {
  event_type : event_type;
  direction : side;
  time_ns : int;
  order : order;
}

type queue_position_delta = {
  side : side;
  price : Price.t;
  delta : int;
  start_queue_position : int;
}

module OrderMap = Map.Make(OrderId)
module PriceMap = Map.Make(Price)

type price_level = {
  total_volume : int;
  queue_rev : (int * int) list;
}

type book = {
  orders : order OrderMap.t;
  bids : price_level PriceMap.t;
  asks : price_level PriceMap.t;
}

let get_target_order_details book msg =
  match OrderMap.find_opt msg.order.id book.orders with
  | Some target_order ->
      let is_full_remove =
        match msg.event_type with
        | Delete -> true
        | _ -> target_order.size <= msg.order.size
      in
      (Some msg.order.id, min msg.order.size target_order.size, is_full_remove)
  | None ->
      let anon_id = -msg.order.price in
      match OrderMap.find_opt anon_id book.orders with
      | Some target_order ->
          let is_full_remove = target_order.size <= msg.order.size in
          (Some anon_id, min msg.order.size target_order.size, is_full_remove)
      | None ->
          (None, msg.order.size, false)

let apply_queue_reduction target_oid remove_qty level is_full_remove orders =
  let queue = List.rev level.queue_rev in
  let rec go acc_queue acc_pos remaining_queue =
    match remaining_queue with
    | [] -> (List.rev acc_queue, 0, 0)
    | (oid, pos) :: rest ->
        if oid = target_oid then
          let start_pos = acc_pos in
          let delta = -remove_qty in
          let new_acc = if is_full_remove then acc_queue else (oid, pos) :: acc_queue in
          (List.rev_append new_acc rest, delta, start_pos)
        else
          let size = match OrderMap.find_opt oid orders with Some o -> o.size | None -> 0 in
          go ((oid, pos) :: acc_queue) (acc_pos + size) rest
  in
  let new_queue_rev, delta, start_pos = go [] 0 queue in
  let new_total_volume = level.total_volume - remove_qty in
  ({ total_volume = new_total_volume; queue_rev = new_queue_rev }, delta, start_pos)

let reduce_liquidity book msg =
  let target_order_id_opt, remove_qty, is_full_remove =
    match msg.event_type with
    | ExecuteHidden -> (None, 0, false)
    | _ -> get_target_order_details book msg
  in
  match target_order_id_opt with
  | None ->
      let target_map = match msg.direction with Sell -> book.asks | Buy -> book.bids in
      let visible_level_opt = PriceMap.find_opt msg.order.price target_map in
      let total_visible_size = match visible_level_opt with Some l -> l.total_volume | None -> 0 in
      if total_visible_size > 0 then
        match visible_level_opt with
        | None -> (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = total_visible_size })
        | Some level ->
            let new_volume = max 0 (level.total_volume - remove_qty) in
            let new_map =
              if new_volume = 0 && level.queue_rev = [] then
                PriceMap.remove msg.order.price target_map
              else
                PriceMap.add msg.order.price { total_volume = new_volume; queue_rev = level.queue_rev } target_map
            in
            let new_book = match msg.direction with
              | Sell -> { book with asks = new_map }
              | Buy -> { book with bids = new_map }
            in
            (new_book, { side = msg.direction; price = msg.order.price; delta = -remove_qty; start_queue_position = 0 })
      else
        (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = total_visible_size })
  | Some target_order_id ->
      match OrderMap.find_opt target_order_id book.orders with
      | None ->
          (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
      | Some target_order ->
          let new_orders =
            if is_full_remove then OrderMap.remove target_order_id book.orders
            else OrderMap.add target_order_id { target_order with size = target_order.size - remove_qty } book.orders
          in
          let update_side map =
            match PriceMap.find_opt target_order.price map with
            | None -> (map, 0, 0)
            | Some old_level ->
                let new_level, delta, start_pos = apply_queue_reduction target_order_id remove_qty old_level is_full_remove book.orders in
                let new_map =
                  if new_level.total_volume > 0 || new_level.queue_rev <> [] then
                    PriceMap.add target_order.price new_level map
                  else
                    PriceMap.remove target_order.price map
                in
                (new_map, delta, start_pos)
          in
          match msg.direction with
          | Sell ->
              let new_asks, delta, start_pos = update_side book.asks in
              ({ orders = new_orders; bids = book.bids; asks = new_asks },
               { side = Sell; price = target_order.price; delta; start_queue_position = start_pos })
          | Buy ->
              let new_bids, delta, start_pos = update_side book.bids in
              ({ orders = new_orders; bids = new_bids; asks = book.asks },
               { side = Buy; price = target_order.price; delta; start_queue_position = start_pos })

let process_initial_order book msg =
  let is_buy = match msg.direction with Buy -> true | Sell -> false in
  let final_orders = OrderMap.add msg.order.id msg.order book.orders in
  if is_buy then
    let new_bids =
      let level =
        match PriceMap.find_opt msg.order.price book.bids with
        | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
        | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0)] }
      in
      PriceMap.add msg.order.price level book.bids
    in
    { orders = final_orders; bids = new_bids; asks = book.asks }
  else
    let new_asks =
      let level =
        match PriceMap.find_opt msg.order.price book.asks with
        | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
        | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0)] }
      in
      PriceMap.add msg.order.price level book.asks
    in
    { orders = final_orders; bids = book.bids; asks = new_asks }

let process_message book msg =
  let default_delta = { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 } in
  match msg.event_type with
  | Submit -> (process_initial_order book msg, default_delta)
  | Cancel | Delete | ExecuteVisible | ExecuteHidden ->
      let (b, _) = reduce_liquidity book msg in (b, default_delta)
  | _ -> (book, default_delta)

let rec take_n n l =
  if n <= 0 then []
  else match l with
    | [] -> []
    | x :: xs -> x :: take_n (n - 1) xs

let rec combine_levels fuel asks bids acc =
  if fuel <= 0 then List.rev acc
  else match asks, bids with
    | [], [] -> List.rev acc
    | (ap, al) :: at_asks, (bp, bl) :: bt_bids ->
        combine_levels (fuel - 1) at_asks bt_bids (bl.total_volume :: bp :: al.total_volume :: ap :: acc)
    | (ap, al) :: at_asks, [] ->
        combine_levels (fuel - 1) at_asks [] (0 :: 0 :: al.total_volume :: ap :: acc)
    | [], (bp, bl) :: bt_bids ->
        combine_levels (fuel - 1) [] bt_bids (bl.total_volume :: bp :: 0 :: 0 :: acc)

let get_top_n_levels book n =
  let best_asks = take_n n (PriceMap.bindings book.asks) in
  let best_bids = take_n n (List.rev (PriceMap.bindings book.bids)) in
  combine_levels n best_asks best_bids []

let get_next_queue_position book price dir =
  let map0 = match dir with
    | Buy -> book.bids
    | Sell -> book.asks
  in
  match PriceMap.find_opt price map0 with
  | Some l -> l.total_volume
  | None -> 0

let empty_book = { orders = OrderMap.empty; bids = PriceMap.empty; asks = PriceMap.empty }
