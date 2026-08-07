module IntMap = Map.Make(Int)
module IntSet = Set.Make(Int)

type active_order = { id : int; price : int; size : int }
type desired_quote = { price : int; size : int }

type action =
  | Submit of int * int * Models.side (* price, size, side *)
  | Cancel of int                     (* order_id *)
  | Modify of int * int               (* order_id, new_size *)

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
