module type S = sig
  type t
  type fill_callback = order_id:int -> size:int -> price:int -> unit
  type cancel_callback = order_id:int -> unit

  val init : unit -> t
  val submit_limit : t -> price:int -> size:int -> side:Models.side -> int
  val cancel : t -> order_id:int -> unit
  
  val register_fill_callback : t -> fill_callback -> unit
  val register_cancel_callback : t -> cancel_callback -> unit
end
