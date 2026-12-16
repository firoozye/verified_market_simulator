module Make (Book : Order_book.S) : sig
  type strategy_id = int

  type state = {
    positions : int Map.Make(Int).t; (* strategy_id -> position *)
    desired_bids : int Map.Make(Int).t Map.Make(Int).t; (* strategy_id -> price -> size *)
    desired_asks : int Map.Make(Int).t Map.Make(Int).t; (* strategy_id -> price -> size *)
    active_orders : (int * Models.side * int * int) list; (* actual orders sent: id, side, price, size *)
    next_order_id : int;
  }

  val default_state : state

  (* Updates a specific sub-strategy's desired quotes and position,
     re-nets the ladders, and returns the updated aggregator state and actions *)
  val update_strategy_quotes :
    state ->
    strategy_id ->
    position:int ->
    desired_bids:(int * int) list -> (* (price, size) list *)
    desired_asks:(int * int) list -> (* (price, size) list *)
    state * Mm_utils.action list
end
