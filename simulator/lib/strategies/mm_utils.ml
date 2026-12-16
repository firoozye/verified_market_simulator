module IntMap = Map.Make(Int)
module IntSet = Set.Make(Int)

type active_order = { id : int; price : int; size : int }
type desired_quote = { price : int; size : int }

type action =
  | Submit of int * int * Models.side (* price, size, side *)
  | Cancel of int                     (* order_id *)
  | Modify of int * int               (* order_id, new_size *)

type inventory_state = {
  bid_ok   : bool;
  ask_ok   : bool;
  urgency  : float;
  q_target : int;
}

let neutral_inventory = { bid_ok = true; ask_ok = true; urgency = 0.0; q_target = 0 }

let reconcile (active : active_order list) (desired : desired_quote list) (side : Models.side) : action list =
  (* 1. Map resting orders by price to check for existing priority *)
  let resting_by_price = List.fold_left (fun acc (ord : active_order) -> 
    IntMap.add ord.price ord acc
  ) IntMap.empty active in

  (* 2. Reconcile desired quotes against resting orders *)
  let (actions, matched_ids) = List.fold_left (fun (acts, matched) (quote : desired_quote) ->
    match IntMap.find_opt quote.price resting_by_price with
    | Some (existing : active_order) ->
        if existing.size = quote.size then
          (* Price and size match: Keep resting order to preserve queue priority *)
          (acts, IntSet.add existing.id matched)
        else
          (* Size changed: Issue modify *)
          (Modify (existing.id, quote.size) :: acts, IntSet.add existing.id matched)
    | None ->
        (* No resting order at this price: Submit new limit order *)
        (Submit (quote.price, quote.size, side) :: acts, matched)
  ) ([], IntSet.empty) desired in

  (* 3. Cancel any active resting orders that are no longer in our desired quotes *)
  let cancels = List.fold_left (fun acc (ord : active_order) ->
    if IntSet.mem ord.id matched_ids then acc
    else Cancel ord.id :: acc
  ) [] active in

  cancels @ actions

let calculate_volatility_stop (bid : int) (ask : int) (max_spread : int) : bool =
  let spread = ask - bid in
  spread > max_spread

module SimpleQuoting = struct
  let get_spreads ~mid ~half_width =
    (mid - half_width, mid + half_width)
end

module AvellanedaStoikov = struct
  type params = {
    gamma : float;
    sigma : float;
    kappa : float;
    terminal_t : float;
  }

  let calculate_reservation_price params ~mid ~position ~time_left =
    let q = float_of_int position in
    mid -. (q *. params.gamma *. (params.sigma ** 2.0) *. time_left)

  let calculate_optimal_spreads params ~time_left =
    let val_term = 1.0 +. (params.gamma /. params.kappa) in
    let spread_half = (1.0 /. params.gamma) *. log val_term in
    (spread_half, spread_half)
end

module DepthProfile = struct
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

  let unit_weights = { price_beta = 1.0; oi_beta = 0.0; intercept = 0.0 }

  type params = {
    curve        : curve;
    weights      : feature_weights;
    dead_zone    : float;
    supply_slope : float;
    max_size     : int;
    max_levels   : int;
    tick_size    : int;
  }

  let composite weights ~price_dev ~oi_dev =
    weights.price_beta *. price_dev +. weights.oi_beta *. oi_dev +. weights.intercept

  let apply_curve curve ~phi ~dead_zone =
    let eff = phi -. dead_zone in
    if eff <= 0.0 then 0.0
    else match curve with
    | Linear         -> eff
    | Polynomial e   -> eff ** e
    | Exponential    -> 1.0 -. exp (-. eff)
    | Step           -> 1.0
    | Sigmoid k      -> 2.0 /. (1.0 +. exp (-. k *. eff)) -. 1.0
    | Piecewise []   -> eff
    | Piecewise pts  ->
        let rec interp = function
          | [] | [_]                       -> (snd (List.hd (List.rev pts)))
          | (x0, y0) :: ((x1, y1) :: _ as rest) ->
              if eff <= x0 then y0
              else if eff <= x1 then y0 +. (eff -. x0) *. (y1 -. y0) /. (x1 -. x0)
              else interp rest
        in
        interp pts

  let desired_quotes p ~fair_price ~best_price ~oi_dev ~side =
    let dir = match side with Models.Buy -> -1 | Models.Sell -> 1 in
    let rec loop i acc =
      if i >= p.max_levels then List.rev acc
      else
        let level_price = best_price + dir * i * p.tick_size in
        let price_dev =
          match side with
          | Models.Buy  -> float_of_int (fair_price - level_price) /. float_of_int p.tick_size
          | Models.Sell -> float_of_int (level_price - fair_price) /. float_of_int p.tick_size
        in
        let phi = composite p.weights ~price_dev ~oi_dev in
        let raw_frac = apply_curve p.curve ~phi ~dead_zone:p.dead_zone in
        if raw_frac <= 0.0 then List.rev acc
        else begin
          let size = min p.max_size (max 0 (int_of_float (raw_frac *. p.supply_slope +. 0.9999))) in
          let acc' = if size > 0 then { price = level_price; size } :: acc else acc in
          loop (i + 1) acc'
        end
    in
    loop 0 []
end

module SplineBound = struct
  type spline_params = {
    q_threshold : float;
    q_max : float;
    penalty_max : float;
    base_slope : float;
  }

  let calculate_penalty params q =
    let abs_q = abs_float q in
    let sign = if q >= 0.0 then 1.0 else -1.0 in
    if abs_q <= params.q_threshold then
      params.base_slope *. q
    else if abs_q >= params.q_max then
      sign *. params.penalty_max
    else
      let y = abs_q -. params.q_threshold in
      let y_max = params.q_max -. params.q_threshold in
      let d = params.base_slope *. params.q_threshold in
      let c = params.base_slope in
      (* Calculate the a coefficient for the cubic spline: a*y^3 + c*y + d = penalty_max at y_max *)
      let a = (params.penalty_max -. d -. (c *. y_max)) /. (y_max ** 3.0) in
      let val_pos = (a *. (y ** 3.0)) +. (c *. y) +. d in
      sign *. val_pos
end
