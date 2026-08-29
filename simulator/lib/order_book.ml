module type S = sig
  type t
  type book_type = L2 | L3
  val book_type : book_type
  val empty : t
  val process_message : t -> Models.message -> t
  val process_initial_order : t -> Models.message -> t
  val get_best_bid_ask : t -> int * int
  val get_volume_at : t -> int -> Models.side -> int
  val estimate_fill_probability : t -> price:int -> size:int -> Models.side -> float
  val calculate_toxicity : t -> float
end

open Models

type book_type = L2 | L3

module L3Book : S with type t = Models.book = struct
  type t = Models.book
  type book_type = L2 | L3
  let book_type = L3
  
  let empty = Extracted_proofs.Market_book_extracted.empty0
  
  let process_message book msg = fst (Extracted_proofs.Market_book_extracted.process_message book msg)
  let process_initial_order = Extracted_proofs.Market_book_extracted.process_initial_order
  
  module PriceMap = Models.PriceMap
  
  let get_best_bid_ask book =
    let best_bid = match PriceMap.max_binding_opt book.Models.bids with Some (p, _) -> p | None -> 0 in
    let best_ask = match PriceMap.min_binding_opt book.Models.asks with Some (p, _) -> p | None -> 0 in
    (best_bid, best_ask)
    
  let get_volume_at book price side =
    let levels = match side with Buy -> book.Models.bids | Sell -> book.Models.asks in
    match PriceMap.find_opt price levels with
    | Some lvl -> lvl.Models.total_volume
    | None -> 0
    
  let estimate_fill_probability book ~price ~size side =
    let q_ahead = get_volume_at book price side in
    let q_max = 5000 in
    let base_prob = 1.0 -. (float_of_int q_ahead /. float_of_int q_max) in
    max 0.0 (min 1.0 base_prob)
    
  let calculate_toxicity book =
    let (best_bid, best_ask) = get_best_bid_ask book in
    if best_bid = 0 || best_ask = 0 then 0.0
    else
      let bid_vol = get_volume_at book best_bid Buy in
      let ask_vol = get_volume_at book best_ask Sell in
      let total_top_vol = max (bid_vol + ask_vol) 1 in
      float_of_int (bid_vol - ask_vol) /. float_of_int total_top_vol
end

module L2Book : S = struct
  type book_type = L2 | L3
  let book_type = L2
  
  type t = {
    bids : int Models.PriceMap.t;
    asks : int Models.PriceMap.t;
    orders : (int * int * Models.side) Models.OrderMap.t;
  }
  
  let empty = {
    bids = Models.PriceMap.empty;
    asks = Models.PriceMap.empty;
    orders = Models.OrderMap.empty;
  }
  
  module PriceMap = Models.PriceMap
  module OrderMap = Models.OrderMap
  
  let process_message book msg =
    let id = msg.order.id in
    let price = msg.order.price in
    let size = msg.order.size in
    let side = msg.direction in
    match msg.event_type with
    | Submit ->
        let next_orders = OrderMap.add id (price, size, side) book.orders in
        let levels = match side with Buy -> book.bids | Sell -> book.asks in
        let old_vol = match PriceMap.find_opt price levels with Some v -> v | None -> 0 in
        let next_levels = PriceMap.add price (old_vol + size) levels in
        if side = Buy then { book with bids = next_levels; orders = next_orders }
        else { book with asks = next_levels; orders = next_orders }
        
    | Cancel | Delete ->
        (match OrderMap.find_opt id book.orders with
         | Some (price, old_size, side) ->
             let dec_size = min old_size size in
             let next_orders =
               if dec_size >= old_size then OrderMap.remove id book.orders
               else OrderMap.add id (price, old_size - dec_size, side) book.orders
             in
             let levels = match side with Buy -> book.bids | Sell -> book.asks in
             let old_vol = match PriceMap.find_opt price levels with Some v -> v | None -> 0 in
             let next_levels =
               let nv = old_vol - dec_size in
               if nv <= 0 then PriceMap.remove price levels
               else PriceMap.add price nv levels
             in
             if side = Buy then { bids = next_levels; asks = book.asks; orders = next_orders }
             else { bids = book.bids; asks = next_levels; orders = next_orders }
         | None -> book)
         
    | ExecuteVisible | ExecuteHidden ->
        (match OrderMap.find_opt id book.orders with
         | Some (price, old_size, side) ->
             let dec_size = min old_size size in
             let next_orders =
               if dec_size >= old_size then OrderMap.remove id book.orders
               else OrderMap.add id (price, old_size - dec_size, side) book.orders
             in
             let levels = match side with Buy -> book.bids | Sell -> book.asks in
             let old_vol = match PriceMap.find_opt price levels with Some v -> v | None -> 0 in
             let next_levels =
               let nv = old_vol - dec_size in
               if nv <= 0 then PriceMap.remove price levels
               else PriceMap.add price nv levels
             in
             if side = Buy then { bids = next_levels; asks = book.asks; orders = next_orders }
             else { bids = book.bids; asks = next_levels; orders = next_orders }
         | None -> book)
         
    | _ -> book
         
  let process_initial_order book msg =
    process_message book msg
    
  let get_best_bid_ask book =
    let best_bid = match PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
    let best_ask = match PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
    (best_bid, best_ask)
    
  let get_volume_at book price side =
    let levels = match side with Buy -> book.bids | Sell -> book.asks in
    match PriceMap.find_opt price levels with
    | Some v -> v
    | None -> 0
    
  let estimate_fill_probability book ~price ~size side =
    let (best_bid, best_ask) = get_best_bid_ask book in
    if best_bid = 0 || best_ask = 0 then 0.5
    else
      let mid = (best_bid + best_ask) / 2 in
      let dist = match side with
        | Buy -> max 0 (mid - price)
        | Sell -> max 0 (price - mid)
      in
      let max_dist = 5000 in
      let base_prob = 1.0 -. (float_of_int dist /. float_of_int max_dist) in
      max 0.0 (min 1.0 base_prob)
      
  let calculate_toxicity book =
    let (best_bid, best_ask) = get_best_bid_ask book in
    if best_bid = 0 || best_ask = 0 then 0.0
    else
      let bid_vol = get_volume_at book best_bid Buy in
      let ask_vol = get_volume_at book best_ask Sell in
      let total_top_vol = max (bid_vol + ask_vol) 1 in
      float_of_int (bid_vol - ask_vol) /. float_of_int total_top_vol
end
