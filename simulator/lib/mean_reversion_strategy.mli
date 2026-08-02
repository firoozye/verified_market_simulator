type state = {
  svol : float;
  lvol : float;
  w : float option;
  pvar : float;
  active_orders : (int * Models.side * int * int) list; (* id, side, price, size *)
  next_order_id : int;
}

val default_state : state

type params = {
  svol_lambda : float;
  lvol_lambda : float;
  w_lambda : float;
  pvar_lambda : float;
  risk_aversion : float;
  half_width_multiplier : float;
  min_half_width_ticks : int;
  max_position : int;
  quote_size : int;
}

val default_params : params

(* Updates the strategy state and outputs the list of execution actions *)
val process : 
  params -> 
  state -> 
  Models.book -> 
  position:int -> 
  interval_vol:float -> 
  state * Mm_utils.action list
