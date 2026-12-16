type active_order = { id : int; price : int; size : int }
type desired_quote = { price : int; size : int }

type action =
  | Submit of int * int * Models.side (* price, size, side *)
  | Cancel of int                     (* order_id *)
  | Modify of int * int               (* order_id, new_size *)

(* Generic inventory control state — computed by the strategy layer, consumed by fast_quoter.
   The fast quoter is agnostic to which method produced these values. *)
type inventory_state = {
  bid_ok   : bool;   (* whether bids are permitted at current position *)
  ask_ok   : bool;   (* whether asks are permitted at current position *)
  urgency  : float;  (* 0 = inside band/neutral, 1 = fully outside — scales corrective aggression *)
  q_target : int;    (* current target position *)
}

val neutral_inventory : inventory_state  (* permits both sides, no urgency *)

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

module DepthProfile : sig
  type curve =
    | Linear
    | Polynomial of float
    | Exponential
    | Step
    | Sigmoid of float
    | Piecewise of (float * float) list

  type feature_weights = {
    price_beta  : float;
    oi_beta     : float;
    intercept   : float;
  }

  val unit_weights : feature_weights

  type params = {
    curve        : curve;
    weights      : feature_weights;
    dead_zone    : float;
    supply_slope : float;
    max_size     : int;
    max_levels   : int;
    tick_size    : int;
  }

  val composite : feature_weights -> price_dev:float -> oi_dev:float -> float
  val apply_curve : curve -> phi:float -> dead_zone:float -> float
  val desired_quotes : params -> fair_price:int -> best_price:int -> oi_dev:float
                    -> side:Models.side -> desired_quote list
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
