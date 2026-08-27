open Models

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

let default_state = {
  svol = 100.0;
  lvol = 100.0;
  w = None;
  pvar = 1e-5;
  active_orders = [];
  next_order_id = 1;
  close_out_start_pos = None;
  close_out_trajectory = None;
  close_out_start_time = None;
}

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

let default_params = {
  svol_lambda = 30.0;
  lvol_lambda = 300.0;
  w_lambda = 300.0;
  pvar_lambda = 1200.0;
  risk_aversion = 0.05;
  half_width_multiplier = 1.5;
  min_half_width_ticks = 5;
  max_position = 1000;
  quote_size = 10;
  hazard_rate = 10000.0;
}

let calculate_slow_signal params state ~mid_price ~interval_vol =
  let dt = 1.0 in
  
  (* 1. Update Volume Tracking *)
  let svol_fact = exp (-. dt /. params.svol_lambda) in
  let lvol_fact = exp (-. dt /. params.lvol_lambda) in
  let new_svol = svol_fact *. state.svol +. (1.0 -. svol_fact) *. interval_vol in
  let new_lvol = lvol_fact *. state.lvol +. (1.0 -. lvol_fact) *. interval_vol in
  let nvol = new_svol /. max new_lvol 1e-5 in
  let nvol = max 0.2 (min 5.0 nvol) in

  (* 2. Update Log Price EWMA *)
  let log_mid = log mid_price in
  let w_prev = match state.w with Some v -> v | None -> log_mid in
  let w_fact = exp (-. dt /. (params.w_lambda /. nvol)) in
  let new_w = w_fact *. w_prev +. (1.0 -. w_fact) *. log_mid in

  (* 3. Update price variance and volatility *)
  let dlog = log_mid -. new_w in
  let pvar_fact = exp (-. dt /. params.pvar_lambda) in
  let new_pvar = pvar_fact *. state.pvar +. (1.0 -. pvar_fact) *. (dlog ** 2.0) in
  let vol = sqrt (max new_pvar 1e-8) in

  (* 4. Quote Spreads log-width scaling with rolling variance and hazard rate *)
  let gamma = params.risk_aversion in
  let kappa = params.hazard_rate in
  let as_width = 0.5 *. (gamma *. new_pvar +. (2.0 /. gamma) *. log (1.0 +. (gamma /. kappa))) in
  let half_width_log = max (float_of_int params.min_half_width_ticks /. mid_price) (params.half_width_multiplier *. (vol +. as_width)) in

  let next_state = {
    svol = new_svol;
    lvol = new_lvol;
    w = Some new_w;
    pvar = new_pvar;
    active_orders = state.active_orders;
    next_order_id = state.next_order_id;
    close_out_start_pos = state.close_out_start_pos;
    close_out_trajectory = state.close_out_trajectory;
    close_out_start_time = state.close_out_start_time;
  } in

  let corr = {
    Corridor_protocol.log_w = new_w;
    half_width_log;
    variance = new_pvar;
    timestamp_ns = 0L;
  } in
  (next_state, corr)

module PriceMap = Map.Make(Price)

let calculate_fast_quotes params state book corr ~position ~time_ns =
  let best_bid = match PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
  let best_ask = match PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
  if best_bid = 0 || best_ask = 0 then (state, [])
  else
    let close_out_start = 56_700_000_000_000 in (* 15:45:00 *)
    let market_close = 57_600_000_000_000 in    (* 16:00:00 *)
    
    let is_close_out = time_ns >= close_out_start in
    
    if is_close_out then begin
      (* 1. Initialize Close-Out Trajectory if not yet set *)
      let (start_pos, traj, start_time) =
        match state.close_out_start_pos, state.close_out_trajectory, state.close_out_start_time with
        | Some sp, Some tr, Some st -> (sp, tr, st)
        | _ ->
            let traj_params = {
              Exec_utils.AlmgrenChriss.total_volume = position;
              total_steps = 90;
              risk_aversion = params.risk_aversion;
              temp_impact = 1e-6;
              perm_impact = 1e-7;
              volatility = sqrt corr.Corridor_protocol.variance;
            } in
            let tr = Exec_utils.AlmgrenChriss.calculate_trajectory traj_params in
            (position, tr, time_ns)
      in
      
      let elapsed_ns = time_ns - start_time in
      let step_duration_ns = 10_000_000_000 in (* 10 seconds *)
      let step_idx = elapsed_ns / step_duration_ns in
      
      let target_pos =
        if step_idx >= List.length traj then 0
        else List.nth traj step_idx
      in
      
      let diff = position - target_pos in
      let theta = 20 in (* tracking tolerance *)
      
      (* 2. Determine target quoting based on tracking error *)
      let (desired_bids, desired_asks) =
        if abs diff <= theta && time_ns < market_close then begin
          (* Passive Close-Out: Quote at inside market to liquidate cleanly *)
          let bid_price = best_bid in
          let ask_price = best_ask in
          let desired_bids = if position < target_pos then [{ Mm_utils.price = bid_price; size = params.quote_size }] else [] in
          let desired_asks = if position > target_pos then [{ Mm_utils.price = ask_price; size = params.quote_size }] else [] in
          (desired_bids, desired_asks)
        end else begin
          (* Aggressive Close-Out: Cross spread to force catch-up *)
          let cross_bid_price = max best_ask best_bid + 50000 in
          let cross_ask_price = min best_ask best_bid - 50000 in
          let desired_bids = if diff < 0 then [{ Mm_utils.price = cross_bid_price; size = abs diff }] else [] in
          let desired_asks = if diff > 0 then [{ Mm_utils.price = cross_ask_price; size = diff }] else [] in
          (desired_bids, desired_asks)
        end
      in
      
      let active_bids = List.filter_map (fun (id, side, p, sz) ->
        if side = Buy then Some { Mm_utils.id; price = p; size = sz } else None
      ) state.active_orders in
      let active_asks = List.filter_map (fun (id, side, p, sz) ->
        if side = Sell then Some { Mm_utils.id; price = p; size = sz } else None
      ) state.active_orders in
      
      let bid_actions = Mm_utils.reconcile active_bids desired_bids Buy in
      let ask_actions = Mm_utils.reconcile active_asks desired_asks Sell in
      let raw_actions = bid_actions @ ask_actions in
      
      let rec apply_actions (acts_out, active_out, next_id) = function
        | [] -> (List.rev acts_out, active_out, next_id)
        | Mm_utils.Submit (p, sz, side) :: rest ->
            let oid = next_id in
            let new_active = (oid, side, p, sz) :: active_out in
            apply_actions (Mm_utils.Submit (p, sz, side) :: acts_out, new_active, next_id + 1) rest
        | Mm_utils.Cancel id :: rest ->
            let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
            apply_actions (Mm_utils.Cancel id :: acts_out, new_active, next_id) rest
        | Mm_utils.Modify (id, sz) :: rest ->
            (try
               let (_, side, p, _) = List.find (fun (oid, _, _, _) -> oid = id) active_out in
               let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
               let new_active = (next_id, side, p, sz) :: new_active in
               let cancel_act = Mm_utils.Cancel id in
               let submit_act = Mm_utils.Submit (p, sz, side) in
               apply_actions (submit_act :: cancel_act :: acts_out, new_active, next_id + 1) rest
             with Not_found ->
               apply_actions (acts_out, active_out, next_id) rest)
      in
      
      let (concrete_actions, next_active_orders, next_id) =
        apply_actions ([], state.active_orders, state.next_order_id) raw_actions
      in
      
      let next_state = {
        state with
        active_orders = next_active_orders;
        next_order_id = next_id;
        close_out_start_pos = Some start_pos;
        close_out_trajectory = Some traj;
        close_out_start_time = Some start_time;
      } in
      (next_state, concrete_actions)
    end else begin
      (* Normal Quoting Mode *)
      let raw_penalty =
        if params.max_position <= 0 then
          float_of_int position *. params.risk_aversion *. corr.Corridor_protocol.variance
        else
          let base_slope = params.risk_aversion *. corr.Corridor_protocol.variance in
          (* Scale inventory threshold by hazard rate *)
          let liquidity_factor = 0.5 +. (0.5 *. log (1.0 +. params.hazard_rate)) in
          let q_threshold = float_of_int params.max_position *. 0.7 *. liquidity_factor in
          let q_max = float_of_int params.max_position *. liquidity_factor in
          let penalty_max = base_slope *. q_threshold *. 3.0 in
          let spline_p = { Mm_utils.SplineBound.q_threshold; q_max; penalty_max; base_slope } in
          Mm_utils.SplineBound.calculate_penalty spline_p (float_of_int position)
      in
      (* Cap the price offset at 40% of the half width to ensure the opposite side quote remains active and close to inside book *)
      let max_offset = 0.40 *. corr.Corridor_protocol.half_width_log in
      let penalty = max (-. max_offset) (min max_offset raw_penalty) in

      let r_log = corr.Corridor_protocol.log_w -. penalty in
      let res_price = exp r_log in

      let bid_price = int_of_float (floor (res_price *. exp (-. corr.Corridor_protocol.half_width_log) +. 0.5)) in
      let ask_price = int_of_float (floor (res_price *. exp corr.Corridor_protocol.half_width_log +. 0.5)) in
      let bid_price = min bid_price best_bid in
      let ask_price = max ask_price best_ask in

      let active_bids = List.filter_map (fun (id, side, p, sz) ->
        if side = Buy then Some { Mm_utils.id; price = p; size = sz } else None
      ) state.active_orders in

      let active_asks = List.filter_map (fun (id, side, p, sz) ->
        if side = Sell then Some { Mm_utils.id; price = p; size = sz } else None
      ) state.active_orders in

      (* Size-based inventory skewing for true two-sided MM *)
      let pos_ratio = float_of_int position /. float_of_int params.max_position in
      let pos_ratio = max (-1.0) (min 1.0 pos_ratio) in

      let bid_size =
        let factor = 1.0 -. pos_ratio in
        int_of_float (float_of_int params.quote_size *. factor)
      in

      let ask_size =
        let factor = 1.0 +. pos_ratio in
        int_of_float (float_of_int params.quote_size *. factor)
      in

      let desired_bids =
        if bid_size > 0 && position + bid_size <= params.max_position then
          [{ Mm_utils.price = bid_price; size = bid_size }]
        else []
      in

      let desired_asks =
        if ask_size > 0 && position - ask_size >= -params.max_position then
          [{ Mm_utils.price = ask_price; size = ask_size }]
        else []
      in

      let bid_actions = Mm_utils.reconcile active_bids desired_bids Buy in
      let ask_actions = Mm_utils.reconcile active_asks desired_asks Sell in
      let raw_actions = bid_actions @ ask_actions in

      let rec apply_actions (acts_out, active_out, next_id) = function
        | [] -> (List.rev acts_out, active_out, next_id)
        | Mm_utils.Submit (p, sz, side) :: rest ->
            let oid = next_id in
            let new_active = (oid, side, p, sz) :: active_out in
            apply_actions (Mm_utils.Submit (p, sz, side) :: acts_out, new_active, next_id + 1) rest
        | Mm_utils.Cancel id :: rest ->
            let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
            apply_actions (Mm_utils.Cancel id :: acts_out, new_active, next_id) rest
        | Mm_utils.Modify (id, sz) :: rest ->
            (try
               let (_, side, p, _) = List.find (fun (oid, _, _, _) -> oid = id) active_out in
               let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
               let new_active = (next_id, side, p, sz) :: new_active in
               let cancel_act = Mm_utils.Cancel id in
               let submit_act = Mm_utils.Submit (p, sz, side) in
               apply_actions (submit_act :: cancel_act :: acts_out, new_active, next_id + 1) rest
             with Not_found ->
               apply_actions (acts_out, active_out, next_id) rest)
      in

      let (concrete_actions, next_active_orders, next_id) =
        apply_actions ([], state.active_orders, state.next_order_id) raw_actions
      in

      let next_state = {
        state with
        active_orders = next_active_orders;
        next_order_id = next_id;
      } in

      (next_state, concrete_actions)
    end

let process params state book ~position ~interval_vol ~time_ns =
  let best_bid = match PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
  let best_ask = match PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
  if best_bid = 0 || best_ask = 0 then (state, [])
  else
    let mid_price = (float_of_int best_bid +. float_of_int best_ask) /. 2.0 in
    let (next_state_slow, corr) = calculate_slow_signal params state ~mid_price ~interval_vol in
    calculate_fast_quotes params next_state_slow book corr ~position ~time_ns
