type ref_order = {
  id : int;
  side : Models.side;
  price : int;
  size : int;
}

type ref_price_level = {
  price : int;
  total_volume : int;
  orders : ref_order list;
}

type ref_book = {
  orders : ref_order Models.OrderMap.t;
  bids : ref_price_level list;
  asks : ref_price_level list;
}

let empty : ref_book = {
  orders = Models.OrderMap.empty;
  bids = [];
  asks = [];
}

let update_or_insert_bid_level (price : int) (add_size : int) (r_order : ref_order) (levels : ref_price_level list) : ref_price_level list =
  let rec loop lvls =
    match lvls with
    | [] -> [{ price; total_volume = add_size; orders = [r_order] }]
    | hd :: tl ->
        if hd.price = price then
          { hd with total_volume = hd.total_volume + add_size; orders = hd.orders @ [r_order] } :: tl
        else if hd.price < price then
          { price; total_volume = add_size; orders = [r_order] } :: hd :: tl
        else
          hd :: loop tl
  in
  loop levels

let update_or_insert_ask_level (price : int) (add_size : int) (r_order : ref_order) (levels : ref_price_level list) : ref_price_level list =
  let rec loop lvls =
    match lvls with
    | [] -> [{ price; total_volume = add_size; orders = [r_order] }]
    | hd :: tl ->
        if hd.price = price then
          { hd with total_volume = hd.total_volume + add_size; orders = hd.orders @ [r_order] } :: tl
        else if hd.price > price then
          { price; total_volume = add_size; orders = [r_order] } :: hd :: tl
        else
          hd :: loop tl
  in
  loop levels

let process_submit (book : ref_book) (msg : Models.message) : ref_book =
  let o = msg.order in
  if o.size <= 0 then book
  else
    let r_order = { id = o.id; side = msg.direction; price = o.price; size = o.size } in
    let new_orders = Models.OrderMap.add o.id r_order book.orders in
    match msg.direction with
    | Buy ->
        { book with orders = new_orders; bids = update_or_insert_bid_level o.price o.size r_order book.bids }
    | Sell ->
        { book with orders = new_orders; asks = update_or_insert_ask_level o.price o.size r_order book.asks }

let update_level_orders target_id remove_qty is_full_remove (lvl : ref_price_level) : ref_price_level option =
  let rec rebuild queue acc_orders =
    match queue with
    | [] -> List.rev acc_orders
    | ord :: rest ->
        if ord.id = target_id then
          if is_full_remove || ord.size <= remove_qty then
            rebuild rest acc_orders
          else
            let updated = { ord with size = ord.size - remove_qty } in
            rebuild rest (updated :: acc_orders)
        else
          rebuild rest (ord :: acc_orders)
  in
  let new_orders = rebuild lvl.orders [] in
  let new_vol = lvl.total_volume - remove_qty in
  if new_vol <= 0 || new_orders = [] then None
  else Some { lvl with total_volume = new_vol; orders = new_orders }

let update_level_head_execution exec_qty (lvl : ref_price_level) (out_map : ref_order Models.OrderMap.t ref) : ref_price_level option =
  let rec consume queue remaining acc_orders =
    match queue with
    | [] -> List.rev acc_orders
    | ord :: rest ->
        if remaining <= 0 then
          consume rest 0 (ord :: acc_orders)
        else if ord.size <= remaining then
          begin
            out_map := Models.OrderMap.remove ord.id !out_map;
            consume rest (remaining - ord.size) acc_orders
          end
        else
          let updated = { ord with size = ord.size - remaining } in
          out_map := Models.OrderMap.add ord.id updated !out_map;
          consume rest 0 (updated :: acc_orders)
  in
  let new_orders = consume lvl.orders exec_qty [] in
  let new_vol = lvl.total_volume - exec_qty in
  if new_vol <= 0 || new_orders = [] then None
  else Some { lvl with total_volume = new_vol; orders = new_orders }

let process_reduction (book : ref_book) (msg : Models.message) is_full_remove : ref_book =
  let target_id = msg.order.id in
  match Models.OrderMap.find_opt target_id book.orders with
  | Some target_order ->
      let remove_qty = if is_full_remove then target_order.size else min msg.order.size target_order.size in
      let new_orders =
        if is_full_remove then
          Models.OrderMap.remove target_id book.orders
        else
          Models.OrderMap.add target_id { target_order with size = target_order.size - remove_qty } book.orders
      in
      let update_levels levels =
        List.filter_map (fun (lvl : ref_price_level) ->
          if lvl.price = target_order.price then
            update_level_orders target_id remove_qty is_full_remove lvl
          else Some lvl
        ) levels
      in
      if msg.direction = Buy then
        { book with orders = new_orders; bids = update_levels book.bids }
      else
        { book with orders = new_orders; asks = update_levels book.asks }
  | None ->
      if msg.event_type = ExecuteVisible || msg.event_type = ExecuteHidden then
        let req_price = msg.order.price in
        let exec_qty = msg.order.size in
        let out_map = ref book.orders in
        let update_levels levels =
          List.filter_map (fun (lvl : ref_price_level) ->
            if lvl.price = req_price then
              update_level_head_execution exec_qty lvl out_map
            else Some lvl
          ) levels
        in
        if msg.direction = Buy then
          { book with orders = !out_map; bids = update_levels book.bids }
        else
          { book with orders = !out_map; asks = update_levels book.asks }
      else
        book

let process_message (book : ref_book) (msg : Models.message) : ref_book =
  match msg.event_type with
  | Submit -> process_submit book msg
  | Cancel -> process_reduction book msg false
  | Delete -> process_reduction book msg true
  | ExecuteVisible -> process_reduction book msg false
  | ExecuteHidden -> process_reduction book msg false
  | _ -> book

let rec take_n n list =
  match n, list with
  | 0, _ | _, [] -> []
  | n, x :: xs -> x :: take_n (n - 1) xs

let get_top_n_levels (book : ref_book) n =
  let top_bids = take_n n book.bids |> List.map (fun l -> (l.price, l.total_volume)) in
  let top_asks = take_n n book.asks |> List.map (fun l -> (l.price, l.total_volume)) in
  (top_bids, top_asks)

let get_best_bid (book : ref_book) =
  match book.bids with
  | [] -> None
  | lvl :: _ -> Some (lvl.price, lvl.total_volume)

let get_best_ask (book : ref_book) =
  match book.asks with
  | [] -> None
  | lvl :: _ -> Some (lvl.price, lvl.total_volume)

let total_volume_buy (book : ref_book) =
  List.fold_left (fun acc lvl -> acc + lvl.total_volume) 0 book.bids

let total_volume_sell (book : ref_book) =
  List.fold_left (fun acc lvl -> acc + lvl.total_volume) 0 book.asks

let order_count (book : ref_book) =
  Models.OrderMap.cardinal book.orders
