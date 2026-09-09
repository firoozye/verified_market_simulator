module L3FillProb = struct
  type abs_state = {
    abs : float;
    abs_inv : float;
  }

  let init_abs = { abs = 0.0; abs_inv = 0.0 }

  let update_abs state ~bid_vol ~ask_vol ~alpha =
    let total = float_of_int (bid_vol + ask_vol) in
    let new_abs =
      if state.abs = 0.0 then total
      else (1.0 -. alpha) *. state.abs +. alpha *. total
    in
    let new_abs_inv = if new_abs > 0.0 then 1.0 /. new_abs else 0.0 in
    { abs = new_abs; abs_inv = new_abs_inv }

  (* pen = min(adj_max, size_ahead * abs_inv); fill_prob = 1 - min(1, pen * adj_ticks) *)
  let estimate ~size_ahead ~abs_inv ~adj_ticks ~adj_max =
    if abs_inv = 0.0 then 0.5
    else
      let pen = Float.min adj_max (float_of_int size_ahead *. abs_inv) in
      Float.max 0.0 (1.0 -. Float.min 1.0 (pen *. adj_ticks))
end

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

module L2FlatBook : S = struct
  module OrderMap = Map.Make(Int)
  
  type t = {
    mutable ref_price : int;
    bids : int array;
    asks : int array;
    mutable orders : (int * int * side) OrderMap.t;
    mutable best_bid : int;
    mutable best_ask : int;
  }

  type book_type = L2 | L3
  let book_type = L2
  
  let get_best_bid_ask book = (book.best_bid, book.best_ask)

  let empty = {
    ref_price = 0;
    bids = Array.make 10000 0;
    asks = Array.make 10000 0;
    orders = OrderMap.empty;
    best_bid = 0;
    best_ask = 0;
  }

  let best_bid book = book.best_bid
  let best_ask book = book.best_ask
  let get_mid book = if book.best_bid = 0 || book.best_ask = 0 then book.ref_price else (book.best_bid + book.best_ask) / 2

  let volume_at_price book ~price =
    if book.ref_price = 0 then 0
    else
      let bid_idx = book.ref_price - price in
      let ask_idx = price - book.ref_price in
      if bid_idx >= 0 && bid_idx < 10000 then book.bids.(bid_idx)
      else if ask_idx >= 0 && ask_idx < 10000 then book.asks.(ask_idx)
      else 0

  let recalculate_bests book =
    let found_bid = ref 0 in
    let i = ref 0 in
    while !found_bid = 0 && !i < 10000 do
      if book.bids.(!i) > 0 then found_bid := book.ref_price - !i;
      incr i
    done;
    book.best_bid <- !found_bid;

    let found_ask = ref 0 in
    let j = ref 0 in
    while !found_ask = 0 && !j < 10000 do
      if book.asks.(!j) > 0 then found_ask := book.ref_price + !j;
      incr j
    done;
    book.best_ask <- !found_ask

  let slide_book book new_ref =
    let old_ref = book.ref_price in
    let diff = new_ref - old_ref in
    book.ref_price <- new_ref;
    if abs diff >= 10000 then begin
      Array.fill book.bids 0 10000 0;
      Array.fill book.asks 0 10000 0
    end else begin
      let temp_bids = Array.make 10000 0 in
      let temp_asks = Array.make 10000 0 in
      for i = 0 to 9999 do
        let price = old_ref - i in
        let new_bid_idx = new_ref - price in
        if new_bid_idx >= 0 && new_bid_idx < 10000 then temp_bids.(new_bid_idx) <- book.bids.(i);
        
        let ask_price = old_ref + i in
        let new_ask_idx = ask_price - new_ref in
        if new_ask_idx >= 0 && new_ask_idx < 10000 then temp_asks.(new_ask_idx) <- book.asks.(i)
      done;
      Array.blit temp_bids 0 book.bids 0 10000;
      Array.blit temp_asks 0 book.asks 0 10000
    end;
    recalculate_bests book

  let process_message book (msg : Models.message) =
    if book.ref_price = 0 then book.ref_price <- msg.order.price;
    
    let price = msg.order.price in
    if msg.direction = Buy then begin
      let bid_idx = book.ref_price - price in
      if bid_idx < 0 || bid_idx >= 10000 then slide_book book price
    end else begin
      let ask_idx = price - book.ref_price in
      if ask_idx < 0 || ask_idx >= 10000 then slide_book book price
    end;

    let bid_idx = book.ref_price - price in
    let ask_idx = price - book.ref_price in
    
    (match msg.event_type with
     | Submit ->
         let size = msg.order.size in
         book.orders <- OrderMap.add msg.order.id (price, size, msg.direction) book.orders;
         if msg.direction = Buy then begin
           book.bids.(bid_idx) <- book.bids.(bid_idx) + size;
           if price > book.best_bid then book.best_bid <- price
         end else begin
           book.asks.(ask_idx) <- book.asks.(ask_idx) + size;
           if book.best_ask = 0 || price < book.best_ask then book.best_ask <- price
         end
     | Cancel | Delete ->
         (match OrderMap.find_opt msg.order.id book.orders with
          | Some (oprice, osize, odir) ->
              book.orders <- OrderMap.remove msg.order.id book.orders;
              let obid_idx = book.ref_price - oprice in
              let oask_idx = oprice - book.ref_price in
              if odir = Buy then begin
                book.bids.(obid_idx) <- max 0 (book.bids.(obid_idx) - osize);
                if oprice = book.best_bid then recalculate_bests book
              end else begin
                book.asks.(oask_idx) <- max 0 (book.asks.(oask_idx) - osize);
                if oprice = book.best_ask then recalculate_bests book
              end
          | None -> ())
     | ExecuteVisible | ExecuteHidden ->
         (match OrderMap.find_opt msg.order.id book.orders with
          | Some (oprice, osize, odir) ->
              let exec_size = msg.order.size in
              let remain_size = max 0 (osize - exec_size) in
              if remain_size = 0 then
                book.orders <- OrderMap.remove msg.order.id book.orders
              else
                book.orders <- OrderMap.add msg.order.id (oprice, remain_size, odir) book.orders;
              let obid_idx = book.ref_price - oprice in
              let oask_idx = oprice - book.ref_price in
              if odir = Buy then begin
                book.bids.(obid_idx) <- max 0 (book.bids.(obid_idx) - exec_size);
                if oprice = book.best_bid && remain_size = 0 then recalculate_bests book
              end else begin
                book.asks.(oask_idx) <- max 0 (book.asks.(oask_idx) - exec_size);
                if oprice = book.best_ask && remain_size = 0 then recalculate_bests book
              end
          | None -> ())
     | _ -> ());
    book

  let process_initial_order book msg =
    process_message book msg

  let get_volume_at book price side =
    if book.ref_price = 0 then 0
    else match side with
    | Buy ->
        let bid_idx = book.ref_price - price in
        if bid_idx >= 0 && bid_idx < 10000 then book.bids.(bid_idx) else 0
    | Sell ->
        let ask_idx = price - book.ref_price in
        if ask_idx >= 0 && ask_idx < 10000 then book.asks.(ask_idx) else 0

  let estimate_fill_probability book ~price ~size side =
    let (best_bid, best_ask) = (book.best_bid, book.best_ask) in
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
    let (best_bid, best_ask) = (book.best_bid, book.best_ask) in
    if best_bid = 0 || best_ask = 0 then 0.0
    else
      let bid_vol = get_volume_at book best_bid Buy in
      let ask_vol = get_volume_at book best_ask Sell in
      let total_top_vol = max (bid_vol + ask_vol) 1 in
      float_of_int (bid_vol - ask_vol) /. float_of_int total_top_vol
end
