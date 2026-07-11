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

let rec match_order is_buy price aggressive_size orders map =
  if aggressive_size = 0L then (0L, orders, map)
  else
    let best_opt = if is_buy then PriceMap.min_binding_opt map else PriceMap.max_binding_opt map in
    match best_opt with
    | None -> (aggressive_size, orders, map)
    | Some (best_price, best_level) ->
        let crosses = if is_buy then price >= best_price else price <= best_price in
        if not crosses then (aggressive_size, orders, map)
        else
          let match_against_level rem_sz queue_rev orders_map =
            let queue = List.rev queue_rev in
            let rec go sz acc ords = function
              | [] -> (sz, List.rev acc, ords)
              | (oid, pos) :: rest ->
                  if sz = 0L then (0L, List.rev_append acc ((oid, pos) :: rest), ords)
                  else
                    match OrderMap.find_opt oid ords with
                    | None -> go sz acc ords rest
                    | Some o ->
                        if o.size <= sz then
                          go (Int64.sub sz o.size) acc (OrderMap.remove oid ords) rest
                        else
                          go 0L ((oid, pos) :: acc) (OrderMap.add oid { o with size = Int64.sub o.size sz } ords) rest
            in
            go rem_sz [] orders_map queue
          in
          let (rem_sz, new_queue_rev, new_orders) = match_against_level aggressive_size best_level.queue_rev orders in
          let new_map =
            if new_queue_rev = [] then PriceMap.remove best_price map
            else PriceMap.add best_price { queue_rev = new_queue_rev; total_volume = Int64.sub best_level.total_volume (Int64.sub aggressive_size rem_sz) } map
          in
          match_order is_buy price rem_sz new_orders new_map

let process_new_order book msg =
  let is_buy = msg.direction = Buy in
  let target_map = if is_buy then book.asks else book.bids in
  let (remaining_size, new_orders, new_target_map) = match_order is_buy msg.order.price msg.order.size book.orders target_map in
  
  let final_orders =
    if remaining_size > 0L then OrderMap.add msg.order.id { msg.order with size = remaining_size } new_orders
    else new_orders
  in
  
  if is_buy then
    let new_bids =
      if remaining_size > 0L then
        let level =
          match PriceMap.find_opt msg.order.price book.bids with
          | Some l -> { total_volume = Int64.add l.total_volume remaining_size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
          | None -> { total_volume = remaining_size; queue_rev = [(msg.order.id, 0L)] }
        in
        PriceMap.add msg.order.price level book.bids
      else book.bids
    in
    { orders = final_orders; bids = new_bids; asks = new_target_map }
  else
    let new_asks =
      if remaining_size > 0L then
        let level =
          match PriceMap.find_opt msg.order.price book.asks with
          | Some l -> { total_volume = Int64.add l.total_volume remaining_size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
          | None -> { total_volume = remaining_size; queue_rev = [(msg.order.id, 0L)] }
        in
        PriceMap.add msg.order.price level book.asks
      else book.asks
    in
    { orders = final_orders; bids = new_target_map; asks = new_asks }

let process_message book msg =
  let default_delta = { side = msg.direction; price = msg.order.price; delta = 0L; start_queue_position = 0L } in
  match msg.event_type with
  | Submit -> (process_new_order book msg, default_delta)
  | Cancel | Delete ->
      let (b, _) = reduce_liquidity book msg in
      (b, default_delta)
  | _ -> (book, default_delta)

let to_lobster_csv book n =
  let asks = PriceMap.bindings book.asks in
  let bids = PriceMap.bindings book.bids in
  let rec take_n acc lst n =
    if n = 0 then List.rev acc
    else match lst with
    | [] -> List.rev acc
    | hd :: tl -> take_n (hd :: acc) tl (n - 1)
  in
  let best_asks = take_n [] asks n in
  let best_bids = take_n [] (List.rev bids) n in
  let rec combine asks bids acc =
    match asks, bids with
    | [], [] -> List.rev acc
    | (ap, al) :: at, (bp, bl) :: bt -> combine at bt (bl.total_volume :: bp :: al.total_volume :: ap :: acc)
    | (ap, al) :: at, [] -> combine at [] (0L :: 0L :: al.total_volume :: ap :: acc)
    | [], (bp, bl) :: bt -> combine [] bt (bl.total_volume :: bp :: 0L :: 0L :: acc)
  in
  let combined = combine best_asks best_bids [] in
  String.concat "," (List.map Int64.to_string combined)
