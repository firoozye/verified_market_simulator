module L3FillProb : sig
  type abs_state = { abs : float; abs_inv : float }
  val init_abs : abs_state
  val update_abs : abs_state -> bid_vol:int -> ask_vol:int -> alpha:float -> abs_state
  val estimate : size_ahead:int -> abs_inv:float -> adj_ticks:float -> adj_max:float -> float
end

module type S = sig
  type t
  
  type book_type = L2 | L3
  
  val book_type : book_type
  
  val empty : t
  
  val process_message : t -> Models.message -> t
  
  val process_initial_order : t -> Models.message -> t
  
  (* Returns (best_bid, best_ask), returning 0 if empty *)
  val get_best_bid_ask : t -> int * int
  
  (* Returns aggregate volume resting at the given price level *)
  val get_volume_at : t -> int -> Models.side -> int
  
  (* Abstract fill probability estimator *)
  val estimate_fill_probability : t -> price:int -> size:int -> Models.side -> float
  
  (* Abstract toxicity metric (OFI or similar) *)
  val calculate_toxicity : t -> float
end

module L3Book : S with type t = Market_book.t
module L2Book : S
module L2FlatBook : S
