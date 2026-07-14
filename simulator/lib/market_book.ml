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
            let rec go sz acc ords lst =
              if sz = 0L then
                let total_matched = Int64.sub rem_sz sz in
                let acc_fixed = match acc with
                  | [] -> []
                  | (oid, _) :: _ -> [(oid, 0L)]
                in
                let lst_fixed = List.map (fun (oid, p) -> (oid, Int64.sub p total_matched)) lst in
                (0L, List.rev_append lst_fixed acc_fixed, ords)
              else match lst with
              | [] -> (sz, acc, ords)
              | (oid, pos) :: rest ->
                  match OrderMap.find_opt oid ords with
                  | None -> go sz acc ords rest
                  | Some o ->
                      if o.size <= sz then begin
                        go (Int64.sub sz o.size) acc (OrderMap.remove oid ords) rest
                      end else begin
                        go 0L ((oid, pos) :: acc) (OrderMap.add oid { o with size = Int64.sub o.size sz } ords) rest
                      end
            in
            go rem_sz [] orders_map queue
          in
          let (rem_sz, new_queue_rev, new_orders) = match_against_level aggressive_size best_level.queue_rev orders in
          let new_map =
            if new_queue_rev = [] then PriceMap.remove best_price map
            else PriceMap.add best_price { queue_rev = new_queue_rev; total_volume = Int64.sub best_level.total_volume (Int64.sub aggressive_size rem_sz) } map
          in
          match_order is_buy price rem_sz new_orders new_map

let process_new_order book msg is_ioc =
  let is_buy = msg.direction = Buy in
  let target_map = if is_buy then book.asks else book.bids in
  let (remaining_size, new_orders, new_target_map) = match_order is_buy msg.order.price msg.order.size book.orders target_map in
  
  let final_orders =
    if remaining_size > 0L && not is_ioc then begin
      OrderMap.add msg.order.id { msg.order with size = remaining_size } new_orders
    end else new_orders
  in

  if remaining_size > 0L && is_ioc then begin
    Printf.printf "DEBUG IOC NOT FULLY CONSUMED: OrderID %Ld expected to match %Ld but %Ld shares were thrown away at Price %Ld\n%!"
      msg.order.id msg.order.size remaining_size msg.order.price
  end;
  
  if is_buy then
    let new_bids =
      if remaining_size > 0L && not is_ioc then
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
      if remaining_size > 0L && not is_ioc then
        let level =
          match PriceMap.find_opt msg.order.price book.asks with
          | Some l -> { total_volume = Int64.add l.total_volume remaining_size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
          | None -> { total_volume = remaining_size; queue_rev = [(msg.order.id, 0L)] }
        in
        PriceMap.add msg.order.price level book.asks
      else book.asks
    in
    { orders = final_orders; bids = new_target_map; asks = new_asks }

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
      if msg.order.size > target_order.size then
        Printf.printf "WARNING: Cancel size (%Ld) > resting size (%Ld) for OrderID %Ld at Price %Ld\n%!"
          msg.order.size target_order.size msg.order.id msg.order.price;
      (Some msg.order.id, min msg.order.size target_order.size, is_full_remove)
  | None ->
      let anon_id = Int64.neg msg.order.price in
      match OrderMap.find_opt anon_id book.orders with
      | Some target_order ->
          let is_full_remove = target_order.size <= msg.order.size in
          if msg.order.size > target_order.size then
            Printf.printf "WARNING: Cancel size (%Ld) > resting size (%Ld) for Anon Block ID %Ld at Price %Ld\n%!"
              msg.order.size target_order.size anon_id msg.order.price;
          (Some anon_id, min msg.order.size target_order.size, is_full_remove)
      | None ->
          if msg.event_type = Cancel || msg.event_type = Delete then
            Printf.printf "ERROR: Cannot find OrderID %Ld to cancel %Ld shares at Price %Ld\n%!"
              msg.order.id msg.order.size msg.order.price;
          (None, 0L, false)

let reduce_liquidity book msg =
  let target_order_id_opt, remove_qty, is_full_remove =
    if msg.event_type = ExecuteHidden then (None, 0L, false)
    else get_target_order_details book msg
  in
  match target_order_id_opt with
  | None ->
      let target_map = match msg.direction with Sell -> book.asks | Buy -> book.bids in
      let visible_level_opt = PriceMap.find_opt msg.order.price target_map in
      let total_visible_size = match visible_level_opt with Some l -> l.total_volume | None -> 0L in
      if total_visible_size > 0L && (msg.event_type = Cancel || msg.event_type = Delete) then
        match visible_level_opt with
        | None -> failwith "impossible"
        | Some level ->
            let queue = List.rev level.queue_rev in
            let rec go sz acc ords lst =
              if sz = 0L then
                let total_matched = Int64.sub msg.order.size sz in
                let acc_fixed = match acc with [] -> [] | (oid, _) :: _ -> [(oid, 0L)] in
                let lst_fixed = List.map (fun (oid, p) -> (oid, Int64.sub p total_matched)) lst in
                (0L, List.rev_append lst_fixed acc_fixed, ords)
              else match lst with
              | [] -> (sz, acc, ords)
              | (oid, pos) :: rest ->
                  match OrderMap.find_opt oid ords with
                  | None -> go sz acc ords rest
                  | Some o ->
                      if o.size <= sz then
                        go (Int64.sub sz o.size) acc (OrderMap.remove oid ords) rest
                      else
                        go 0L ((oid, pos) :: acc) (OrderMap.add oid { o with size = Int64.sub o.size sz } ords) rest
            in
            let (rem_sz, new_queue_rev, new_orders) = go msg.order.size [] book.orders queue in
            let removed_size = Int64.sub msg.order.size rem_sz in
            let new_map =
              if new_queue_rev = [] then PriceMap.remove msg.order.price target_map
              else PriceMap.add msg.order.price { queue_rev = new_queue_rev; total_volume = Int64.sub level.total_volume removed_size } target_map
            in
            let new_book = match msg.direction with
              | Sell -> { book with orders = new_orders; asks = new_map }
              | Buy -> { book with orders = new_orders; bids = new_map }
            in
            (new_book, { side = msg.direction; price = msg.order.price; delta = Int64.neg removed_size; start_queue_position = 0L })
      else
        (book, { side = msg.direction; price = msg.order.price; delta = 0L; start_queue_position = total_visible_size })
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

let process_initial_order book msg =
  if msg.order.id = 815557141L then Printf.printf "DEBUG 815557141: process_initial_order added\n%!";
  let is_buy = msg.direction = Buy in
  let final_orders = OrderMap.add msg.order.id msg.order book.orders in
  if is_buy then
    let new_bids =
      let level =
        match PriceMap.find_opt msg.order.price book.bids with
        | Some l -> { total_volume = Int64.add l.total_volume msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
        | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0L)] }
      in
      PriceMap.add msg.order.price level book.bids
    in
    { orders = final_orders; bids = new_bids; asks = book.asks }
  else
    let new_asks =
      let level =
        match PriceMap.find_opt msg.order.price book.asks with
        | Some l -> { total_volume = Int64.add l.total_volume msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
        | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0L)] }
      in
      PriceMap.add msg.order.price level book.asks
    in
    { orders = final_orders; bids = book.bids; asks = new_asks }

let process_message book msg =
  let default_delta = { side = msg.direction; price = msg.order.price; delta = 0L; start_queue_position = 0L } in
  match msg.event_type with
  | Submit -> (process_new_order book msg false, default_delta)
  | SubmitIOC -> (process_new_order book msg true, default_delta)
  | Cancel | Delete ->
      let (b, _) = reduce_liquidity book msg in
      (b, default_delta)
  | _ -> (book, default_delta)

let get_top_n_levels book n =
  let take_n seq n =
    let rec aux seq n acc =
      if n = 0 then List.rev acc
      else match seq () with
      | Seq.Nil -> List.rev acc
      | Seq.Cons (x, next) -> aux next (n - 1) (x :: acc)
    in
    aux seq n []
  in
  let best_asks = take_n (PriceMap.to_seq book.asks) n in
  let best_bids = take_n (PriceMap.to_rev_seq book.bids) n in
  let rec combine asks bids acc =
    match asks, bids with
    | [], [] -> List.rev acc
    | (ap, al) :: at, (bp, bl) :: bt -> combine at bt (bl.total_volume :: bp :: al.total_volume :: ap :: acc)
    | (ap, al) :: at, [] -> combine at [] (0L :: 0L :: al.total_volume :: ap :: acc)
    | [], (bp, bl) :: bt -> combine [] bt (bl.total_volume :: bp :: 0L :: 0L :: acc)
  in
  combine best_asks best_bids []

let to_lobster_csv book n =
  let combined = get_top_n_levels book n in
  String.concat "," (List.map Int64.to_string combined)
