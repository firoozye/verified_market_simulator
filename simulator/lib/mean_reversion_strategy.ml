open Models

module Make (Book : Order_book.S) = struct
  type stop_loss_level = Normal | Defend | Reduce | Liquidate

  type state = {
    svol : float;
    lvol : float;
    w : float option;
    pvar : float;
    active_orders : (int * Models.side * int * int) list; (* id, side, price, size *)
    next_order_id : int;
    sl_level : stop_loss_level;
    sl_ref_price : int option;
    sl_breach_start_time : int option;
    close_out_start_pos : int option;
    close_out_trajectory : int list option;
    close_out_start_time : int option;
  }

  let default_state = {
    svol = 0.0;
    lvol = 0.0;
    w = None;
    pvar = 1e-4;
    active_orders = [];
    next_order_id = 1;
    sl_level = Normal;
    sl_ref_price = None;
    sl_breach_start_time = None;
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
    sl_defend_threshold : int;
    sl_reduce_threshold : int;
    sl_liquidate_threshold : int;
    sl_reset_threshold : int;
    sl_persistence_duration_ns : int;
  }

  let default_params = {
    svol_lambda = 100.0;
    lvol_lambda = 1000.0;
    w_lambda = 300.0;
    pvar_lambda = 500.0;
    risk_aversion = 0.05;
    half_width_multiplier = 1.5;
    min_half_width_ticks = 4;
    max_position = 1000;
    quote_size = 10;
    hazard_rate = 10000.0;
    sl_defend_threshold = 2000;
    sl_reduce_threshold = 4000;
    sl_liquidate_threshold = 6000;
    sl_reset_threshold = 1000;
    sl_persistence_duration_ns = 5_000_000_000;
  }

  let calculate_slow_signal params state ~mid_price ~interval_vol =
    let dt = 1.0 in
    let new_svol =
      if state.svol = 0.0 then interval_vol
      else
        let svol_fact = exp (-. dt /. params.svol_lambda) in
        svol_fact *. state.svol +. (1.0 -. svol_fact) *. interval_vol
    in
    let new_lvol =
      if state.lvol = 0.0 then interval_vol
      else
        let lvol_fact = exp (-. dt /. params.lvol_lambda) in
        lvol_fact *. state.lvol +. (1.0 -. lvol_fact) *. interval_vol
    in

    let log_mid = log mid_price in
    let new_w =
      match state.w with
      | None -> log_mid
      | Some prev_w ->
          let w_fact = exp (-. dt /. params.w_lambda) in
          w_fact *. prev_w +. (1.0 -. w_fact) *. log_mid
    in

    let dlog = log_mid -. new_w in
    let pvar_fact = exp (-. dt /. params.pvar_lambda) in
    let new_pvar = pvar_fact *. state.pvar +. (1.0 -. pvar_fact) *. (dlog ** 2.0) in
    let vol = sqrt (max new_pvar 1e-8) in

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
      Slow_signal.log_w = new_w;
      half_width_log;
      variance = new_pvar;
      timestamp_ns = 0L;
      abs = 0.0;
      oi_ref = 0.0;
      oi_beta = 0.0;
      intercept_adj = 0.0;
    } in
    (next_state, corr)

  module FastQuoter = Fast_quoter.Make (Book)

  let translate_state_to_fast (s : state) : FastQuoter.state = {
    FastQuoter.active_orders = s.active_orders;
    next_order_id = s.next_order_id;
    sl_level = (match s.sl_level with
      | Normal -> FastQuoter.Normal
      | Defend -> FastQuoter.Defend
      | Reduce -> FastQuoter.Reduce
      | Liquidate -> FastQuoter.Liquidate);
    sl_ref_price = s.sl_ref_price;
    sl_breach_start_time = s.sl_breach_start_time;
    close_out_start_pos = s.close_out_start_pos;
    close_out_trajectory = s.close_out_trajectory;
    close_out_start_time = s.close_out_start_time;
    abs_state = Order_book.L3FillProb.init_abs;
  }

  let translate_state_from_fast (s : state) (fs : FastQuoter.state) : state = {
    s with
    active_orders = fs.active_orders;
    next_order_id = fs.next_order_id;
    sl_level = (match fs.sl_level with
      | FastQuoter.Normal -> Normal
      | FastQuoter.Defend -> Defend
      | FastQuoter.Reduce -> Reduce
      | FastQuoter.Liquidate -> Liquidate);
    sl_ref_price = fs.sl_ref_price;
    sl_breach_start_time = fs.sl_breach_start_time;
    close_out_start_pos = fs.close_out_start_pos;
    close_out_trajectory = fs.close_out_trajectory;
    close_out_start_time = fs.close_out_start_time;
  }

  let translate_params (p : params) : FastQuoter.params = {
    FastQuoter.max_position = p.max_position;
    quote_size = p.quote_size;
    risk_aversion = p.risk_aversion;
    hazard_rate = p.hazard_rate;
    sl_defend_threshold = p.sl_defend_threshold;
    sl_reduce_threshold = p.sl_reduce_threshold;
    sl_liquidate_threshold = p.sl_liquidate_threshold;
    sl_reset_threshold = p.sl_reset_threshold;
    sl_persistence_duration_ns = p.sl_persistence_duration_ns;
    tick_size = FastQuoter.default_params.tick_size;
    max_quote_levels = FastQuoter.default_params.max_quote_levels;
    min_fill_prob = FastQuoter.default_params.min_fill_prob;
    l3_adj_ticks = FastQuoter.default_params.l3_adj_ticks;
    l3_adj_max = FastQuoter.default_params.l3_adj_max;
    abs_alpha = FastQuoter.default_params.abs_alpha;
    depth_curve = FastQuoter.default_params.depth_curve;
  }

  let calculate_fast_quotes params state book corr policy ~position ~time_ns =
    let fast_params = translate_params params in
    let fast_state = translate_state_to_fast state in
    let (next_fast_state, actions) =
      FastQuoter.calculate_fast_quotes fast_params fast_state book corr policy
        Mm_utils.neutral_inventory ~position ~time_ns
    in
    let next_state = translate_state_from_fast state next_fast_state in
    (next_state, actions)

  let process params state book ~position ~interval_vol ~time_ns =
    let (best_bid, best_ask) = Book.get_best_bid_ask book in
    if best_bid = 0 || best_ask = 0 then (state, [])
    else
      let mid_price = (float_of_int best_bid +. float_of_int best_ask) /. 2.0 in
      let (next_state_slow, corr) = calculate_slow_signal params state ~mid_price ~interval_vol in
      let close_out_start = 56_700_000_000_000 in
      let market_close = 57_600_000_000_000 in
      let policy =
        if time_ns >= close_out_start then
          Slow_signal.Directional (Slow_signal.AlmgrenChriss {
            target_qty = position;
            end_time_ns = market_close;
            risk_aversion = params.risk_aversion;
          })
        else
          Slow_signal.Passive (Slow_signal.AvellanedaStoikov {
            max_pos = params.max_position;
            target_pos = 0;
          })
      in
      calculate_fast_quotes params next_state_slow book corr policy ~position ~time_ns
end
