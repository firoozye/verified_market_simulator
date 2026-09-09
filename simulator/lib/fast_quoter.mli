module Make (Book : Order_book.S) : sig
  type stop_loss_level = Normal | Defend | Reduce | Liquidate

  type state = {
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
    (* ABS tracker for L3 fill probability *)
    abs_state : Order_book.L3FillProb.abs_state;
  }

  val default_state : state

  type params = {
    max_position : int;
    quote_size : int;
    risk_aversion : float;
    hazard_rate : float;
    (* Stop-Loss thresholds *)
    sl_defend_threshold : int;
    sl_reduce_threshold : int;
    sl_liquidate_threshold : int;
    sl_reset_threshold : int;
    sl_persistence_duration_ns : int;
    (* Multi-level quoting (DepthProfile) *)
    tick_size : int;
    max_quote_levels : int;
    min_fill_prob : float;
    l3_adj_ticks : float;    (* fill prob adj_ticks parameter *)
    l3_adj_max : float;      (* fill prob adj_max parameter *)
    abs_alpha : float;       (* EWMA alpha for ABS tracker *)
    depth_curve : Mm_utils.DepthProfile.curve;
  }

  val default_params : params

  val calculate_fast_quotes :
    params ->
    state ->
    Book.t ->
    Slow_signal.t ->
    Slow_signal.execution_policy ->
    Mm_utils.inventory_state ->
    position:int ->
    time_ns:int ->
    state * Mm_utils.action list
end
