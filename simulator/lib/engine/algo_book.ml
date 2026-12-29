open Models

type algo_order = {
  id : OrderId.t;
  seq : int;
  size : Size.t;
  price : Price.t;
  direction : side;
  filled_size : Size.t;
  queue_position : int;
}

type algo_order_queue = algo_order list

module PriceMap = Map.Make(Price)

type t = {
  bids : algo_order_queue PriceMap.t;
  asks : algo_order_queue PriceMap.t;
  pnl : int;
  position : int;
  next_seq : int;
}

let empty = {
  bids = PriceMap.empty;
  asks = PriceMap.empty;
  pnl = 0;
  position = 0;
  next_seq = 0;
}

module Extr = Extracted_proofs.Algo_book_extracted
open Extr

let to_strategy_order (o: algo_order) : Extr.strategy_order =
  {
    so_id = o.id;
    so_seq = o.seq;
    so_side = o.direction;
    so_price = o.price;
    so_size = o.size;
    so_queue_pos = o.queue_position;
    so_filled = o.filled_size;
  }

let of_strategy_order (so: Extr.strategy_order) : algo_order =
  {
    id = so.so_id;
    seq = so.so_seq;
    size = so.so_size;
    price = so.so_price;
    direction = so.so_side;
    filled_size = so.so_filled;
    queue_position = so.so_queue_pos;
  }

let rec insert_sorted (o: algo_order) = function
  | [] -> [o]
  | hd :: tl ->
      if o.queue_position < hd.queue_position || (o.queue_position = hd.queue_position && o.seq < hd.seq) then
        o :: hd :: tl
      else
        hd :: insert_sorted o tl

let add_new_message book msg queue_position =
  let seq = book.next_seq in
  let order = {
    id = msg.order.id;
    seq;
    size = msg.order.size;
    price = msg.order.price;
    direction = msg.direction;
    filled_size = 0;
    queue_position;
  } in
  let book = { book with next_seq = seq + 1 } in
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
      let so = to_strategy_order o in
      let so' = Extr.canonical_apply_delta delta so in
      of_strategy_order so'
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

let find_order_remaining book order_id =
  let rec find_in_map map =
    let found = ref None in
    PriceMap.iter (fun _ q ->
      match !found with
      | Some _ -> ()
      | None ->
          List.iter (fun o ->
            if o.id = order_id then found := Some (max 0 (o.size - o.filled_size))
          ) q
    ) map;
    !found
  in
  match find_in_map book.bids with
  | Some _ as res -> res
  | None -> find_in_map book.asks

let find_order_at book ~order_id ~direction ~price =
  let map = match direction with Buy -> book.bids | Sell -> book.asks in
  match PriceMap.find_opt price map with
  | None -> None
  | Some q ->
      (match List.find_opt (fun o -> o.id = order_id) q with
       | Some o -> Some (max 0 (o.size - o.filled_size))
       | None -> None)

let resting_order_count book =
  let count_map m = PriceMap.fold (fun _ q acc -> acc + List.length q) m 0 in
  count_map book.bids + count_map book.asks

let cancel_order book msg =
  if msg.order.size <= 0 then book
  else
    let update_queue q =
      List.filter_map (fun o ->
        if o.id = msg.order.id then
          let new_size = max 0 ((o.size - o.filled_size) - msg.order.size) in
          if new_size > 0 then Some { o with size = o.filled_size + new_size } else None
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
  price : Price.t;
  filled_size : Size.t;
  cummulated_filled_size : Size.t;
  is_fully_filled : bool;
}

type historical_order_execution = {
  direction : side;
  price : Price.t;
  executed_size : Size.t;
  queue_position : int;
}

let match_with_market_execution book (delta: queue_position_delta) =
  let target_map = match delta.side with Buy -> book.bids | Sell -> book.asks in
  match PriceMap.find_opt delta.price target_map with
  | None -> (book, [])
  | Some q ->
      let so_list = List.map to_strategy_order q in
      let avail = max 0 (- delta.delta) in
      let ((so_list', fills), _remaining_avail) =
        Extr.match_execution_level delta avail so_list
      in
      let rec process_results so_l f_l acc_reports acc_q new_pnl new_pos =
        match so_l, f_l with
        | [], [] -> (List.rev acc_q, List.rev acc_reports, new_pnl, new_pos)
        | so' :: rest_so, fill :: rest_f ->
            let (next_reports, next_pnl, next_pos) =
              if fill > 0 then
                let report = {
                  order_id = so'.so_id;
                  price = so'.so_price;
                  filled_size = fill;
                  cummulated_filled_size = so'.so_filled;
                  is_fully_filled = (so'.so_filled = so'.so_size);
                } in
                let (pos_delta, pnl_delta) = match delta.side with
                  | Buy -> (fill, ~-fill * delta.price)
                  | Sell -> (~-fill, fill * delta.price)
                in
                (report :: acc_reports, new_pnl + pnl_delta, new_pos + pos_delta)
              else
                (acc_reports, new_pnl, new_pos)
            in
            let next_q =
              if so'.so_filled < so'.so_size then
                (of_strategy_order so') :: acc_q
              else
                acc_q
            in
            process_results rest_so rest_f next_reports next_q next_pnl next_pos
        | _, _ -> (List.rev acc_q, List.rev acc_reports, new_pnl, new_pos)
      in
      let (new_q, reports, new_pnl, new_pos) =
        process_results so_list' fills [] [] book.pnl book.position
      in
      let new_target_map =
        if new_q = [] then PriceMap.remove delta.price target_map
        else PriceMap.add delta.price new_q target_map
      in
      let new_book = match delta.side with
        | Buy -> { book with bids = new_target_map; pnl = new_pnl; position = new_pos }
        | Sell -> { book with asks = new_target_map; pnl = new_pnl; position = new_pos }
      in
      (new_book, reports)
