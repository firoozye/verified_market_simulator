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
  }

  val default_params : params

  val calculate_fast_quotes :
    params ->
    state ->
    Book.t ->
    Corridor_protocol.t ->
    position:int ->
    time_ns:int ->
    state * Mm_utils.action list
end
