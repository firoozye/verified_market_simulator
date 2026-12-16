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

val empty : ref_book
val process_message : ref_book -> Models.message -> ref_book
val get_top_n_levels : ref_book -> int -> (int * int) list * (int * int) list
val get_best_bid : ref_book -> (int * int) option
val get_best_ask : ref_book -> (int * int) option
val total_volume_buy : ref_book -> int
val total_volume_sell : ref_book -> int
val order_count : ref_book -> int
