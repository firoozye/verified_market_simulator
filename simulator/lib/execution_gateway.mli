type fill_callback = order_id:int -> size:int -> price:int -> unit
type cancel_callback = order_id:int -> unit

module type S = sig
  type t
  val init : allow_aggressive:bool -> t
  
  val update_market_state : t -> best_bid:int -> best_ask:int -> unit
  
  (* Returns order_id on success, or -1 if rejected by the pre-trade risk check *)
  val submit_limit : t -> price:int -> size:int -> side:Models.side -> int
  val cancel : t -> order_id:int -> unit
  
  val register_fill_callback : t -> fill_callback -> unit
  val register_cancel_callback : t -> cancel_callback -> unit
end
