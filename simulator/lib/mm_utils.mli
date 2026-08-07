type active_order = { id : int; price : int; size : int }
type desired_quote = { price : int; size : int }

type action =
  | Submit of int * int * Models.side (* price, size, side *)
  | Cancel of int                     (* order_id *)
  | Modify of int * int               (* order_id, new_size *)

val reconcile : active_order list -> desired_quote list -> Models.side -> action list
val calculate_volatility_stop : int -> int -> int -> bool (* bid, ask, max_spread -> stop_quoting *)

module SimpleQuoting : sig
  val get_spreads : mid:int -> half_width:int -> int * int (* bid, ask *)
end

module AvellanedaStoikov : sig
  type params = {
    gamma : float;      (* Risk aversion parameter *)
    sigma : float;      (* Volatility *)
    kappa : float;      (* Order book liquidity intensity parameter *)
    terminal_t : float; (* End of trading day horizon (seconds) *)
  }

  (* R = s - q * gamma * sigma^2 * (T - t) *)
  val calculate_reservation_price : params -> mid:float -> position:int -> time_left:float -> float

  (* delta_a, delta_b *)
  val calculate_optimal_spreads : params -> time_left:float -> float * float
end

module SplineBound : sig
  type spline_params = {
    q_threshold : float;
    q_max : float;
    penalty_max : float;
    base_slope : float;
  }

  val calculate_penalty : spline_params -> float -> float
end
