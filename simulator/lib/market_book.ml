open Models

module OrderMap = Extracted_proofs.Market_book_extracted.OrderMap
module PriceMap = Extracted_proofs.Market_book_extracted.PriceMap

type t = Extracted_proofs.Market_book_extracted.t0

let empty = Extracted_proofs.Market_book_extracted.empty0

let convert_order (o : Models.order) : Extracted_proofs.Market_book_extracted.order =
  { id = Int64.to_int o.id; size = Int64.to_int o.size; price = Int64.to_int o.price }

let convert_side (s : Models.side) : Extracted_proofs.Market_book_extracted.side =
  match s with Buy -> Buy | Sell -> Sell

let convert_event_type (e : Models.event_type) : Extracted_proofs.Market_book_extracted.event_type =
  match e with
  | Unknown -> Unknown | Submit -> Submit | Cancel -> Cancel | Delete -> Delete
  | ExecuteVisible -> ExecuteVisible | ExecuteHidden -> ExecuteHidden
  | CrossTrade -> CrossTrade | TradingHalt -> TradingHalt

let convert_message (m : Models.message) : Extracted_proofs.Market_book_extracted.message =
  { event_type_val = convert_event_type m.event_type;
    direction = convert_side m.direction;
    time_ns = Int64.to_int m.time_ns;
    order_val = convert_order m.order }

let process_message book msg =
  let (new_book, ext_delta) = Extracted_proofs.Market_book_extracted.process_message book (convert_message msg) in
  let delta : Models.queue_position_delta = {
    side = (match ext_delta.delta_side with Buy -> Buy | Sell -> Sell);
    price = Int64.of_int ext_delta.delta_price;
    delta = Int64.of_int ext_delta.delta_val;
    start_queue_position = Int64.of_int ext_delta.start_queue_position
  } in
  (new_book, delta)

let process_initial_order book msg =
  Extracted_proofs.Market_book_extracted.process_initial_order book (convert_message msg)

let get_top_n_levels book n =
  List.map Int64.of_int (Extracted_proofs.Market_book_extracted.get_top_n_levels book n)

let get_next_queue_position book price dir =
  Int64.of_int (Extracted_proofs.Market_book_extracted.get_next_queue_position book (Int64.to_int price) (convert_side dir))

let rec get_min_elt (t : 'a PriceMap.t) : (int * 'a) option =
  match t with
  | PriceMap.Raw.Leaf -> None
  | PriceMap.Raw.Node (l, k, v, _, _) ->
      if l = PriceMap.Raw.Leaf then Some (k, v)
      else get_min_elt l

let rec get_max_elt (t : 'a PriceMap.t) : (int * 'a) option =
  match t with
  | PriceMap.Raw.Leaf -> None
  | PriceMap.Raw.Node (_, k, v, r, _) ->
      if r = PriceMap.Raw.Leaf then Some (k, v)
      else get_max_elt r
