open Models

type stop_loss_level = Normal | Defend | Reduce | Liquidate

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
  (* Stop-Loss state *)
  sl_level : stop_loss_level;
  sl_ref_price : int option;
  sl_breach_start_time : int option;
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
  sl_level = Normal;
  sl_ref_price = None;
  sl_breach_start_time = None;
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
  (* Stop-Loss thresholds *)
  sl_defend_threshold : int;
  sl_reduce_threshold : int;
  sl_liquidate_threshold : int;
  sl_reset_threshold : int;
  sl_persistence_duration_ns : int;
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
  sl_defend_threshold = 2000;      (* 20 ticks *)
  sl_reduce_threshold = 4000;      (* 40 ticks *)
  sl_liquidate_threshold = 6000;   (* 60 ticks *)
  sl_reset_threshold = 1000;       (* 10 ticks *)
  sl_persistence_duration_ns = 5_000_000_000; (* 5 seconds *)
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
    sl_level = state.sl_level;
    sl_ref_price = state.sl_ref_price;
    sl_breach_start_time = state.sl_breach_start_time;
  } in

  let corr = {
    Corridor_protocol.log_w = new_w;
    half_width_log;
    variance = new_pvar;
    timestamp_ns = 0L;
    policy = Corridor_protocol.AvellanedaStoikov { max_pos = params.max_position; target_pos = 0 };
  } in
  (next_state, corr)

let translate_state_to_fast (s : state) : Fast_quoter.state = {
  Fast_quoter.active_orders = s.active_orders;
  next_order_id = s.next_order_id;
  sl_level = (match s.sl_level with
    | Normal -> Fast_quoter.Normal
    | Defend -> Fast_quoter.Defend
    | Reduce -> Fast_quoter.Reduce
    | Liquidate -> Fast_quoter.Liquidate);
  sl_ref_price = s.sl_ref_price;
  sl_breach_start_time = s.sl_breach_start_time;
  close_out_start_pos = s.close_out_start_pos;
  close_out_trajectory = s.close_out_trajectory;
  close_out_start_time = s.close_out_start_time;
}

let translate_state_from_fast (s : state) (fs : Fast_quoter.state) : state = {
  s with
  active_orders = fs.active_orders;
  next_order_id = fs.next_order_id;
  sl_level = (match fs.sl_level with
    | Fast_quoter.Normal -> Normal
    | Fast_quoter.Defend -> Defend
    | Fast_quoter.Reduce -> Reduce
    | Fast_quoter.Liquidate -> Liquidate);
  sl_ref_price = fs.sl_ref_price;
  sl_breach_start_time = fs.sl_breach_start_time;
  close_out_start_pos = fs.close_out_start_pos;
  close_out_trajectory = fs.close_out_trajectory;
  close_out_start_time = fs.close_out_start_time;
}

let translate_params (p : params) : Fast_quoter.params = {
  Fast_quoter.max_position = p.max_position;
  quote_size = p.quote_size;
  risk_aversion = p.risk_aversion;
  hazard_rate = p.hazard_rate;
  sl_defend_threshold = p.sl_defend_threshold;
  sl_reduce_threshold = p.sl_reduce_threshold;
  sl_liquidate_threshold = p.sl_liquidate_threshold;
  sl_reset_threshold = p.sl_reset_threshold;
  sl_persistence_duration_ns = p.sl_persistence_duration_ns;
}

let calculate_fast_quotes params state book corr ~position ~time_ns =
  let fast_params = translate_params params in
  let fast_state = translate_state_to_fast state in
  let (next_fast_state, actions) = Fast_quoter.calculate_fast_quotes fast_params fast_state book corr ~position ~time_ns in
  let next_state = translate_state_from_fast state next_fast_state in
  (next_state, actions)

module PriceMap = Map.Make(Price)

let process params state book ~position ~interval_vol ~time_ns =
  let best_bid = match PriceMap.max_binding_opt book.bids with Some (p, _) -> p | None -> 0 in
  let best_ask = match PriceMap.min_binding_opt book.asks with Some (p, _) -> p | None -> 0 in
  if best_bid = 0 || best_ask = 0 then (state, [])
  else
    let mid_price = (float_of_int best_bid +. float_of_int best_ask) /. 2.0 in
    let (next_state_slow, corr) = calculate_slow_signal params state ~mid_price ~interval_vol in
    let close_out_start = 56_700_000_000_000 in
    let market_close = 57_600_000_000_000 in
    let policy =
      if time_ns >= close_out_start then
        Corridor_protocol.AlmgrenChriss {
          target_qty = position;
          end_time_ns = market_close;
          risk_aversion = params.risk_aversion;
        }
      else
        Corridor_protocol.AvellanedaStoikov {
          max_pos = params.max_position;
          target_pos = 0;
        }
    in
    let corr = { corr with policy } in
    calculate_fast_quotes params next_state_slow book corr ~position ~time_ns
