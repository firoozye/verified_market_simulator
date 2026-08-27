type state = {
  svol : float;
  lvol : float;
  w : float option;
  pvar : float;
  active_orders : (int * Models.side * int * int) list; (* id, side, price, size *)
  next_order_id : int;
  (* EOD Close-Out Tracking state *)
  close_out_start_pos : int option;
  close_out_trajectory : int list option;
  close_out_start_time : int option;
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
  hazard_rate : float;
}

val default_params : params

val calculate_slow_signal :
  params ->
  state ->
  mid_price:float ->
  interval_vol:float ->
  state * Corridor_protocol.t

val calculate_fast_quotes :
  params ->
  state ->
  Models.book ->
  Corridor_protocol.t ->
  position:int ->
  time_ns:int ->
  state * Mm_utils.action list

(* Combined entrypoint composed of the decoupled slow and fast steps *)
val process : 
  params -> 
  state -> 
  Models.book -> 
  position:int -> 
  interval_vol:float -> 
  time_ns:int ->
  state * Mm_utils.action list
