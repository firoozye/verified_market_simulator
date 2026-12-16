module OrderMap = Models.OrderMap
module PriceMap = Models.PriceMap

type t = Models.book

let empty = Extracted_proofs.Market_book_extracted.tree_empty

let safe_process_message book msg =
  let ((new_book, delta), accepted) =
    Extracted_proofs.Market_book_extracted.tree_safe_process_message book msg
  in
  (new_book, delta, accepted)

let process_message book msg =
  let (new_book, delta, _) = safe_process_message book msg in
  (new_book, delta)

let process_message_unchecked book msg =
  Extracted_proofs.Market_book_extracted.tree_process_message book msg

let process_message_raw = process_message_unchecked

let process_initial_order book msg =
  Extracted_proofs.Market_book_extracted.tree_process_initial_order book msg

let safe_initialize_from_orders book ~asks ~bids =
  let rec inject_side dir mb = function
    | [] -> Ok mb
    | ({ Models.id = _; price; size } as ord : Models.order) :: rest ->
        if price <= 0 || size <= 0 then Error ord
        else
          let msg = { Models.event_type = Submit; direction = dir; time_ns = 0; order = ord } in
          let (new_mb, _, accepted) = safe_process_message mb msg in
          if accepted then inject_side dir new_mb rest
          else Error ord
  in
  match inject_side Models.Sell book asks with
  | Error _ as err -> err
  | Ok mb_asks -> inject_side Models.Buy mb_asks bids

let safe_initialize_from_messages book msgs =
  let rec loop mb = function
    | [] -> Ok mb
    | (msg : Models.message) :: rest ->
        if msg.order.price <= 0 || msg.order.size <= 0 then Error msg
        else
          let (new_mb, _, accepted) = safe_process_message mb msg in
          if accepted then loop new_mb rest
          else Error msg
  in
  loop book msgs

let get_top_n_levels book n =
  Extracted_proofs.Market_book_extracted.tree_get_top_n_levels book n

let get_next_queue_position book price dir =
  Extracted_proofs.Market_book_extracted.tree_get_next_queue_position book price dir

let check_valid_message book msg =
  Extracted_proofs.Market_book_extracted.tree_check_valid_message book msg

let check_valid_message_cheap book msg =
  Extracted_proofs.Market_book_extracted.tree_check_cheap book msg

let best_bid book =
  match PriceMap.max_binding_opt book.Models.bids with
  | Some (p, _) -> p
  | None -> 0

let best_ask book =
  match PriceMap.min_binding_opt book.Models.asks with
  | Some (p, _) -> p
  | None -> 0

let best_bid_opt book =
  match PriceMap.max_binding_opt book.Models.bids with
  | Some (p, l) -> Some (p, l.Models.total_volume)
  | None -> None

let best_ask_opt book =
  match PriceMap.min_binding_opt book.Models.asks with
  | Some (p, l) -> Some (p, l.Models.total_volume)
  | None -> None

let side_levels book = function
  | Models.Buy -> book.Models.bids
  | Models.Sell -> book.Models.asks

let level_volume book side price =
  match PriceMap.find_opt price (side_levels book side) with
  | Some lvl -> lvl.Models.total_volume
  | None -> 0

let order_position book side price oid =
  match PriceMap.find_opt price (side_levels book side) with
  | Some lvl -> Size_augmented_queue.get_position oid lvl.Models.queue_rev
  | None -> 0

let level_rank book side price cap =
  let rec count seq n =
    if n > cap then n
    else match seq () with
      | Seq.Nil -> n
      | Seq.Cons ((p, _), rest) ->
          let better = match side with Models.Buy -> p > price | Models.Sell -> p < price in
          if better then count rest (n + 1) else n
  in
  match side with
  | Models.Buy -> count (PriceMap.to_rev_seq book.Models.bids) 0
  | Models.Sell -> count (PriceMap.to_seq book.Models.asks) 0

let find_order book oid =
  OrderMap.find_opt oid book.Models.orders

let mem_order book oid =
  OrderMap.mem oid book.Models.orders

let order_count book =
  OrderMap.cardinal book.Models.orders

let level_count book side =
  PriceMap.cardinal (side_levels book side)

exception Stop_iter

let iter_ask_levels_up_to book ~max_price f =
  try
    PriceMap.iter (fun price _ ->
      if price > max_price then raise Stop_iter
      else f ~price
    ) book.Models.asks
  with Stop_iter -> ()

let iter_bid_levels_down_to book ~min_price f =
  let seq = PriceMap.to_rev_seq book.Models.bids in
  let rec loop s =
    match s () with
    | Seq.Nil -> ()
    | Seq.Cons ((price, _), rest) ->
        if price < min_price then ()
        else (f ~price; loop rest)
  in
  loop seq

let iter_level_order_ids book side price f =
  match PriceMap.find_opt price (side_levels book side) with
  | None -> ()
  | Some lvl ->
      let queue = List.rev (Size_augmented_queue.queue_rev_list lvl.Models.queue_rev) in
      List.iter (fun (oid, _) -> f oid) queue

let fold_levels book side f init =
  PriceMap.fold (fun price lvl acc ->
    let fifo = List.rev (Size_augmented_queue.queue_rev_list lvl.Models.queue_rev) in
    f price lvl.Models.total_volume fifo acc
  ) (side_levels book side) init

let equal_orders b1 b2 =
  OrderMap.equal (=) b1.Models.orders b2.Models.orders
