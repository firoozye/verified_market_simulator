module Make (Book : Order_book.S) : sig
  type stop_loss_level = Normal | Defend | Reduce | Liquidate

  type state = {
    svol : float;
    lvol : float;
    w : float option;
    pvar : float;
    active_orders : (int * Models.side * int * int) list; (* id, side, price, size *)
    next_order_id : int;
    (* Stop-Loss state *)
    sl_level : stop_loss_level;
    sl_ref_price : int option;
    sl_breach_start_time : int option;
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
    (* Stop-Loss thresholds *)
    sl_defend_threshold : int;
    sl_reduce_threshold : int;
    sl_liquidate_threshold : int;
    sl_reset_threshold : int;
    sl_persistence_duration_ns : int;
  }

  val default_params : params

  val calculate_slow_signal :
    params ->
    state ->
    mid_price:float ->
    interval_vol:float ->
    state * Slow_signal.t

  val calculate_fast_quotes :
    params ->
    state ->
    Book.t ->
    Slow_signal.t ->
    Slow_signal.execution_policy ->
    position:int ->
    time_ns:int ->
    state * Mm_utils.action list

  (* Combined entrypoint composed of the decoupled slow and fast steps *)
  val process :
    params ->
    state ->
    Book.t ->
    position:int ->
    interval_vol:float ->
    time_ns:int ->
    state * Mm_utils.action list
end
