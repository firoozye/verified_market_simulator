open Models

type algo_order = {
  id : OrderId.t;
  size : Size.t;
  price : Price.t;
  direction : side;
  filled_size : Size.t;
  queue_position : int64;
}

type algo_order_queue = algo_order list

module PriceMap = Map.Make(Price)

type t = {
  bids : algo_order_queue PriceMap.t;
  asks : algo_order_queue PriceMap.t;
  pnl : int64;
  position : int64;
}

let empty = {
  bids = PriceMap.empty;
  asks = PriceMap.empty;
  pnl = 0L;
  position = 0L;
}

let rec insert_sorted (o: algo_order) = function
  | [] -> [o]
  | hd :: tl ->
      if o.queue_position < hd.queue_position || (o.queue_position = hd.queue_position && o.id < hd.id) then
        o :: hd :: tl
      else
        hd :: insert_sorted o tl

let add_new_message book msg queue_position =
  let order = {
    id = msg.order.id;
    size = msg.order.size;
    price = msg.order.price;
    direction = msg.direction;
    filled_size = 0L;
    queue_position;
  } in
  match msg.direction with
  | Sell ->
      let q = match PriceMap.find_opt msg.order.price book.asks with Some q -> q | None -> [] in
      let new_q = insert_sorted order q in
      { book with asks = PriceMap.add msg.order.price new_q book.asks }
  | Buy ->
      let q = match PriceMap.find_opt msg.order.price book.bids with Some q -> q | None -> [] in
      let new_q = insert_sorted order q in
      { book with bids = PriceMap.add msg.order.price new_q book.bids }

let apply_queue_position_delta book (delta: queue_position_delta) =
  let update_queue q =
    List.map (fun o ->
      if o.queue_position >= delta.start_queue_position then
        let new_pos = max delta.start_queue_position (Int64.add o.queue_position delta.delta) in
        { o with queue_position = new_pos }
      else
        o
    ) q
  in
  match delta.side with
  | Sell ->
      (match PriceMap.find_opt delta.price book.asks with
       | None -> book
       | Some q -> { book with asks = PriceMap.add delta.price (update_queue q) book.asks })
  | Buy ->
      (match PriceMap.find_opt delta.price book.bids with
       | None -> book
       | Some q -> { book with bids = PriceMap.add delta.price (update_queue q) book.bids })

let cancel_order book msg =
  let update_queue q =
    List.filter_map (fun o ->
      if o.id = msg.order.id then
        let new_size = max 0L (Int64.sub (Int64.sub o.size o.filled_size) msg.order.size) in
        if new_size > 0L then Some { o with size = Int64.add o.filled_size new_size } else None
      else
        Some o
    ) q
  in
  match msg.direction with
  | Sell ->
      (match PriceMap.find_opt msg.order.price book.asks with
       | None -> book
       | Some q -> { book with asks = PriceMap.add msg.order.price (update_queue q) book.asks })
  | Buy ->
      (match PriceMap.find_opt msg.order.price book.bids with
       | None -> book
       | Some q -> { book with bids = PriceMap.add msg.order.price (update_queue q) book.bids })

let delete_order book msg =
  let update_queue q = List.filter (fun o -> o.id <> msg.order.id) q in
  match msg.direction with
  | Sell ->
      (match PriceMap.find_opt msg.order.price book.asks with
       | None -> book
       | Some q -> { book with asks = PriceMap.add msg.order.price (update_queue q) book.asks })
  | Buy ->
      (match PriceMap.find_opt msg.order.price book.bids with
       | None -> book
       | Some q -> { book with bids = PriceMap.add msg.order.price (update_queue q) book.bids })

type executed_order_report = {
  order_id : OrderId.t;
  filled_size : Size.t;
  cummulated_filled_size : Size.t;
  is_fully_filled : bool;
}

type historical_order_execution = {
  direction : side;
  price : Price.t;
  executed_size : Size.t;
  queue_position : int64;
}

let match_with_market_execution book (exec: historical_order_execution) =
  let exec_start = exec.queue_position in
  let exec_end = Int64.add exec_start exec.executed_size in
  
  let target_map = match exec.direction with Sell -> book.asks | Buy -> book.bids in
  match PriceMap.find_opt exec.price target_map with
  | None -> (book, [])
  | Some q ->
      let rec process_queue q used_size acc_reports acc_q new_pnl new_pos =
        match q with
        | [] -> (List.rev acc_q, List.rev acc_reports, new_pnl, new_pos)
        | o :: rest ->
            let algo_remaining = Int64.sub o.size o.filled_size in
            let algo_start = o.queue_position in
            let algo_end = Int64.add algo_start algo_remaining in
            
            let overlap_qty = max 0L (Int64.sub (min exec_end algo_end) (max exec_start algo_start)) in
            if overlap_qty > 0L && used_size < exec.executed_size then
              let fill_qty = min overlap_qty (Int64.sub exec.executed_size used_size) in
              let new_filled_size = Int64.add o.filled_size fill_qty in
              let new_used_size = Int64.add used_size fill_qty in
              
              let report = {
                order_id = o.id;
                filled_size = fill_qty;
                cummulated_filled_size = new_filled_size;
                is_fully_filled = new_filled_size = o.size;
              } in
              
              let (pos_delta, pnl_delta) = match exec.direction with
                | Buy -> (fill_qty, Int64.mul (Int64.neg fill_qty) exec.price)
                | Sell -> (Int64.neg fill_qty, Int64.mul fill_qty exec.price)
              in
              
              let next_pnl = Int64.add new_pnl pnl_delta in
              let next_pos = Int64.add new_pos pos_delta in
              
              if new_filled_size < o.size then
                let new_o = { o with filled_size = new_filled_size } in
                process_queue rest new_used_size (report :: acc_reports) (new_o :: acc_q) next_pnl next_pos
              else
                process_queue rest new_used_size (report :: acc_reports) acc_q next_pnl next_pos
            else
              process_queue rest used_size acc_reports (o :: acc_q) new_pnl new_pos
      in
      let (new_q, reports, new_pnl, new_pos) = process_queue q 0L [] [] book.pnl book.position in
      let new_target_map =
        if new_q = [] then PriceMap.remove exec.price target_map
        else PriceMap.add exec.price new_q target_map
      in
      let new_book = match exec.direction with
        | Sell -> { book with asks = new_target_map; pnl = new_pnl; position = new_pos }
        | Buy -> { book with bids = new_target_map; pnl = new_pnl; position = new_pos }
      in
      (new_book, reports)
