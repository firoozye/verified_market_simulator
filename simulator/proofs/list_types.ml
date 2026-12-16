(* Mirror of Models.book with the specification's list queue, for the list-queue benchmark variant. *)
type price_level = { total_volume : int; queue_rev : (int * int) list }
type book = { orders : Models.order Models.OrderMap.t; bids : price_level Models.PriceMap.t; asks : price_level Models.PriceMap.t }
let empty_book = { orders = Models.OrderMap.empty; bids = Models.PriceMap.empty; asks = Models.PriceMap.empty }
