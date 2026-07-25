module OrderMap = Extracted_proofs.Market_book_extracted.OrderMap
module PriceMap = Extracted_proofs.Market_book_extracted.PriceMap

type t = Extracted_proofs.Market_book_extracted.t0

let empty = Extracted_proofs.Market_book_extracted.empty0

let process_message book msg =
  Extracted_proofs.Market_book_extracted.process_message book msg

let process_initial_order book msg =
  Extracted_proofs.Market_book_extracted.process_initial_order book msg

let get_top_n_levels book n =
  Extracted_proofs.Market_book_extracted.get_top_n_levels book n

let get_next_queue_position book price dir =
  Extracted_proofs.Market_book_extracted.get_next_queue_position book price dir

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
