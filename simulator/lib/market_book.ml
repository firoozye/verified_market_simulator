module OrderMap = Models.OrderMap
module PriceMap = Models.PriceMap

type t = Models.book

let empty = Extracted_proofs.Market_book_extracted.empty0

let process_message book msg =
  Extracted_proofs.Market_book_extracted.process_message book msg

let process_initial_order book msg =
  Extracted_proofs.Market_book_extracted.process_initial_order book msg

let get_top_n_levels book n =
  Extracted_proofs.Market_book_extracted.get_top_n_levels book n

let get_next_queue_position book price dir =
  Extracted_proofs.Market_book_extracted.get_next_queue_position book price dir

let get_min_elt t = PriceMap.min_binding_opt t
let get_max_elt t = PriceMap.max_binding_opt t
