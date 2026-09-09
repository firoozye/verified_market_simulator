open Models

module Make (Book : Order_book.S) = struct
  type stop_loss_level = Normal | Defend | Reduce | Liquidate

  type state = {
    active_orders : (int * Models.side * int * int) list;
    next_order_id : int;
    sl_level : stop_loss_level;
    sl_ref_price : int option;
    sl_breach_start_time : int option;
    close_out_start_pos : int option;
    close_out_trajectory : int list option;
    close_out_start_time : int option;
    abs_state : Order_book.L3FillProb.abs_state;
  }

  let default_state = {
    active_orders = [];
    next_order_id = 1;
    sl_level = Normal;
    sl_ref_price = None;
    sl_breach_start_time = None;
    close_out_start_pos = None;
    close_out_trajectory = None;
    close_out_start_time = None;
    abs_state = Order_book.L3FillProb.init_abs;
  }

  type params = {
    max_position : int;
    quote_size : int;
    risk_aversion : float;
    hazard_rate : float;
    sl_defend_threshold : int;
    sl_reduce_threshold : int;
    sl_liquidate_threshold : int;
    sl_reset_threshold : int;
    sl_persistence_duration_ns : int;
    tick_size : int;
    max_quote_levels : int;
    min_fill_prob : float;
    l3_adj_ticks : float;
    l3_adj_max : float;
    abs_alpha : float;
    depth_curve : Mm_utils.DepthProfile.curve;
  }

  let default_params = {
    max_position = 1000;
    quote_size = 10;
    risk_aversion = 0.05;
    hazard_rate = 10000.0;
    sl_defend_threshold = 2000;
    sl_reduce_threshold = 4000;
    sl_liquidate_threshold = 6000;
    sl_reset_threshold = 1000;
    sl_persistence_duration_ns = 5_000_000_000;
    tick_size = 100;
    max_quote_levels = 5;
    min_fill_prob = 0.05;
    l3_adj_ticks = 2.0;
    l3_adj_max = 3.0;
    abs_alpha = 0.01;
    depth_curve = Mm_utils.DepthProfile.Linear;
  }

  let calculate_fast_quotes params state book corr policy inv_state ~position ~time_ns =
    let (best_bid, best_ask) = Book.get_best_bid_ask book in
    if best_bid = 0 || best_ask = 0 then (state, [])
    else
      let mid_price = (best_bid + best_ask) / 2 in

      (* 0. Update depth_norm tracker and compute live OI *)
      let bid_vol = Book.get_volume_at book best_bid Buy in
      let ask_vol = Book.get_volume_at book best_ask Sell in
      let next_abs_state = Order_book.L3FillProb.update_abs state.abs_state
        ~bid_vol ~ask_vol ~alpha:params.abs_alpha in
      let total_vol = bid_vol + ask_vol in
      let oi_live = if total_vol > 0
                    then float_of_int (bid_vol - ask_vol) /. float_of_int total_vol
                    else 0.0 in
      let oi_dev = oi_live -. corr.Slow_signal.oi_ref in

      (* 1. Stop-Loss Hysteresis State Machine *)
      let next_ref_price =
        if position = 0 then None
        else match state.sl_ref_price with
        | None -> Some mid_price
        | Some ref_p -> Some ref_p
      in
      
      let gap =
        match next_ref_price with
        | None -> 0
        | Some ref_p ->
            if position > 0 then ref_p - mid_price      (* Long: loss if price drops *)
            else if position < 0 then mid_price - ref_p  (* Short: loss if price rises *)
            else 0
      in
      
      let level_by_mag =
        if gap >= params.sl_liquidate_threshold then Liquidate
        else if gap >= params.sl_reduce_threshold then Reduce
        else if gap >= params.sl_defend_threshold then Defend
        else Normal
      in
      
      let (next_level, next_breach_time) =
        if gap >= params.sl_defend_threshold then
          match state.sl_breach_start_time with
          | None -> (state.sl_level, Some time_ns)
          | Some st ->
              if time_ns - st >= params.sl_persistence_duration_ns then
                let esc_lvl =
                  match state.sl_level with
                  | Normal -> Defend
                  | Defend -> Reduce
                  | Reduce -> Liquidate
                  | Liquidate -> Liquidate
                in
                (esc_lvl, Some st)
              else
                (state.sl_level, Some st)
        else if gap < params.sl_reset_threshold then
          (Normal, None)
        else
          (state.sl_level, None)
      in
      
      let final_level =
        match level_by_mag with
        | Liquidate -> Liquidate
        | Reduce -> (match next_level with Liquidate -> Liquidate | _ -> Reduce)
        | Defend -> (match next_level with Liquidate -> Liquidate | Reduce -> Reduce | _ -> Defend)
        | Normal -> next_level
      in
      
      if final_level <> state.sl_level then
        Printf.printf "[STOP-LOSS] State transition: %s -> %s (position=%d, gap=%d ticks)\n%!"
          (match state.sl_level with Normal -> "Normal" | Defend -> "Defend" | Reduce -> "Reduce" | Liquidate -> "Liquidate")
          (match final_level with Normal -> "Normal" | Defend -> "Defend" | Reduce -> "Reduce" | Liquidate -> "Liquidate")
          position gap;
          
      (* 2. Toxicity Calculation via Abstract Book *)
      let imbalance = Book.calculate_toxicity book in
      let is_toxic_bid = imbalance < -0.8 in
      let is_toxic_ask = imbalance > 0.8 in
      
      let (policy_max_pos, policy_target_pos, is_liquidating, use_slicing, slicing_end_time, slicing_steps, calc_trajectory) =
        match policy with
        | Slow_signal.Passive (Slow_signal.AvellanedaStoikov p) ->
            (p.max_pos, p.target_pos, false, false, 0, 1, fun _ -> [])
        | Slow_signal.Passive (Slow_signal.CarteaJaimungal p) ->
            (p.max_pos, 0, false, false, 0, 1, fun _ -> [])
        | Slow_signal.Passive (Slow_signal.ProprietaryModel p) ->
            (p.max_pos, 0, false, false, 0, 1, fun _ -> [])
        | Slow_signal.Directional (Slow_signal.AlmgrenChriss p) ->
            let calc pos =
              let traj_params = {
                Exec_utils.AlmgrenChriss.total_volume = pos;
                total_steps = 90;
                risk_aversion = p.risk_aversion;
                temp_impact = 1e-6;
                perm_impact = 1e-7;
                volatility = sqrt corr.Slow_signal.variance;
              } in
              Exec_utils.AlmgrenChriss.calculate_trajectory traj_params
            in
            (p.target_qty * 2, p.target_qty, false, true, p.end_time_ns, 90, calc)
        | Slow_signal.Directional (Slow_signal.Twap p) ->
            let calc pos =
              let slices = Exec_utils.Slicing.twap ~total_volume:pos ~steps:p.steps in
              let rec go current_pos = function
                | [] -> [0]
                | s :: ss -> let next_pos = current_pos - s in current_pos :: go next_pos ss
              in
              go pos slices
            in
            (p.target_qty * 2, p.target_qty, false, true, p.end_time_ns, p.steps, calc)
        | Slow_signal.Directional (Slow_signal.Vwap p) ->
            let calc pos =
              let slices = Exec_utils.Slicing.vwap ~total_volume:pos ~steps:p.steps ~volume_curve:p.volume_curve in
              let rec go current_pos = function
                | [] -> [0]
                | s :: ss -> let next_pos = current_pos - s in current_pos :: go next_pos ss
              in
              go pos slices
            in
            (p.target_qty * 2, p.target_qty, false, true, p.end_time_ns, p.steps, calc)
        | Slow_signal.Directional Slow_signal.Direct ->
            (params.max_position, 0, true, false, 0, 1, fun _ -> [])
      in
      
      (* Shared helper: apply reconcile actions, maintaining active order list *)
      let apply_actions active_orders next_order_id raw_actions =
        let rec go (acts_out, active_out, next_id) = function
          | [] -> (List.rev acts_out, active_out, next_id)
          | Mm_utils.Submit (p, sz, side) :: rest ->
              let new_active = (next_id, side, p, sz) :: active_out in
              go (Mm_utils.Submit (p, sz, side) :: acts_out, new_active, next_id + 1) rest
          | Mm_utils.Cancel id :: rest ->
              let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
              go (Mm_utils.Cancel id :: acts_out, new_active, next_id) rest
          | Mm_utils.Modify (id, sz) :: rest ->
              (try
                 let (_, side, p, _) = List.find (fun (oid, _, _, _) -> oid = id) active_out in
                 let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
                 let new_active = (next_id, side, p, sz) :: new_active in
                 go (Mm_utils.Submit (p, sz, side) :: Mm_utils.Cancel id :: acts_out, new_active, next_id + 1) rest
               with Not_found ->
                 go (acts_out, active_out, next_id) rest)
        in
        go ([], active_orders, next_order_id) raw_actions
      in

      if use_slicing then begin
        (* Initialize Close-Out Trajectory if not yet set *)
        let (start_pos, traj, start_time) =
          match state.close_out_start_pos, state.close_out_trajectory, state.close_out_start_time with
          | Some sp, Some tr, Some st -> (sp, tr, st)
          | _ ->
              let tr = calc_trajectory position in
              (position, tr, time_ns)
        in
        
        let elapsed_ns = time_ns - start_time in
        let step_duration_ns =
          if slicing_steps <= 1 then 10_000_000_000
          else max 1_000_000_000 ((slicing_end_time - start_time) / slicing_steps)
        in
        let step_idx = elapsed_ns / step_duration_ns in
        
        let target_pos =
          if step_idx >= List.length traj then 0
          else List.nth traj step_idx
        in
        
        let diff = position - target_pos in
        let theta = 20 in
        
        let (desired_bids, desired_asks) =
          if abs diff <= theta && time_ns < slicing_end_time then begin
            let bid_price = best_bid in
            let ask_price = best_ask in
            let desired_bids = if position < target_pos then [{ Mm_utils.price = bid_price; size = params.quote_size }] else [] in
            let desired_asks = if position > target_pos then [{ Mm_utils.price = ask_price; size = params.quote_size }] else [] in
            (desired_bids, desired_asks)
          end else begin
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

        let raw_actions = Mm_utils.reconcile active_bids desired_bids Buy
                        @ Mm_utils.reconcile active_asks desired_asks Sell in

        let (concrete_actions, next_active_orders, next_id) =
          apply_actions state.active_orders state.next_order_id raw_actions
        in

        let next_state = {
          active_orders = next_active_orders;
          next_order_id = next_id;
          close_out_start_pos = Some start_pos;
          close_out_trajectory = Some traj;
          close_out_start_time = Some start_time;
          sl_level = final_level;
          sl_ref_price = next_ref_price;
          sl_breach_start_time = next_breach_time;
          abs_state = next_abs_state;
        } in
        (next_state, concrete_actions)
      end else begin
        (* Normal Quoting Mode *)
        let active_liquidate = is_liquidating || final_level = Liquidate in

        let (desired_bids, desired_asks) =
          if active_liquidate then
            let cross_bid_price = max best_ask best_bid + 50000 in
            let cross_ask_price = min best_ask best_bid - 50000 in
            let desired_bids = if position < 0 then [{ Mm_utils.price = cross_bid_price; size = abs position }] else [] in
            let desired_asks = if position > 0 then [{ Mm_utils.price = cross_ask_price; size = position }] else [] in
            (desired_bids, desired_asks)
          else if inv_state.Mm_utils.urgency >= 0.6 then begin
            (* Outside parallelogram — corrective cross toward q_target *)
            let q_target = inv_state.Mm_utils.q_target in
            let diff = position - q_target in
            let cross_bid_price = max best_ask best_bid + 50000 in
            let cross_ask_price = min best_ask best_bid - 50000 in
            let desired_bids = if diff < 0 then [{ Mm_utils.price = cross_bid_price; size = min (abs diff) params.quote_size }] else [] in
            let desired_asks = if diff > 0 then [{ Mm_utils.price = cross_ask_price; size = min diff params.quote_size }] else [] in
            (desired_bids, desired_asks)
          end else match policy with
          | Slow_signal.Passive (Slow_signal.ProprietaryModel p) ->
              let bid_price = best_bid in
              let ask_price = best_ask in
              let bid_size = int_of_float (float_of_int params.quote_size *. p.urgency) in
              let ask_size = int_of_float (float_of_int params.quote_size *. p.urgency) in
              let desired_bids =
                if (final_level = Defend || final_level = Reduce || is_toxic_bid) && position > 0 then []
                else if not inv_state.Mm_utils.bid_ok then []
                else if bid_size > 0 && position + bid_size <= p.max_pos then [{ Mm_utils.price = bid_price; size = bid_size }]
                else []
              in
              let desired_asks =
                if (final_level = Defend || final_level = Reduce || is_toxic_ask) && position < 0 then []
                else if not inv_state.Mm_utils.ask_ok then []
                else if ask_size > 0 && position - ask_size >= -p.max_pos then [{ Mm_utils.price = ask_price; size = ask_size }]
                else []
              in
              (desired_bids, desired_asks)
          | _ ->
              (* A-S reservation price with SplineBound penalty *)
              let raw_penalty =
                if policy_max_pos <= 0 then
                  float_of_int (position - policy_target_pos) *. params.risk_aversion *. corr.Slow_signal.variance
                else
                  let base_slope = params.risk_aversion *. corr.Slow_signal.variance in
                  let liquidity_factor = 0.5 +. (0.5 *. log (1.0 +. params.hazard_rate)) in
                  let q_threshold = float_of_int policy_max_pos *. 0.7 *. liquidity_factor in
                  let q_max = float_of_int policy_max_pos *. liquidity_factor in
                  let penalty_max = base_slope *. q_threshold *. 3.0 in
                  let spline_p = { Mm_utils.SplineBound.q_threshold; q_max; penalty_max; base_slope } in
                  Mm_utils.SplineBound.calculate_penalty spline_p (float_of_int (position - policy_target_pos))
              in
              let max_offset = 0.40 *. corr.Slow_signal.half_width_log in
              let penalty = max (-. max_offset) (min max_offset raw_penalty) in
              let r_log = corr.Slow_signal.log_w -. penalty in
              let res_price = exp r_log in

              (* Fair prices: where the strategy values bid/ask *)
              let bid_fair = int_of_float (floor (res_price *. exp (-. corr.Slow_signal.half_width_log) +. 0.5)) in
              let ask_fair = int_of_float (floor (res_price *. exp corr.Slow_signal.half_width_log +. 0.5)) in
              let bid_fair = min bid_fair best_bid in
              let ask_fair = max ask_fair best_ask in

              (* Skew size based on parallelogram urgency (approaching limit → suppress one side) *)
              let urgency = inv_state.Mm_utils.urgency in
              let bid_scale = if position > inv_state.Mm_utils.q_target then max 0.0 (1.0 -. urgency *. 2.0) else 1.0 in
              let ask_scale = if position < inv_state.Mm_utils.q_target then max 0.0 (1.0 -. urgency *. 2.0) else 1.0 in

              (* Multi-level quoting: DepthProfile curve applied to composite signal φ *)
              let supply_slope = float_of_int (max 1 (params.quote_size / (max 1 params.max_quote_levels))) in
              let dw = {
                Mm_utils.DepthProfile.
                price_beta  = 1.0;
                oi_beta     = corr.Slow_signal.oi_beta;
                intercept   = corr.Slow_signal.intercept_adj;
              } in
              let dp = {
                Mm_utils.DepthProfile.
                curve        = params.depth_curve;
                weights      = dw;
                dead_zone    = 0.5;
                supply_slope;
                max_size     = params.quote_size;
                max_levels   = params.max_quote_levels;
                tick_size    = params.tick_size;
              } in

              let abs_inv = if next_abs_state.Order_book.L3FillProb.abs > 0.0
                            then next_abs_state.Order_book.L3FillProb.abs_inv else 0.0 in

              let filter_by_exec_prob side quotes =
                if abs_inv = 0.0 then quotes
                else List.filter (fun (q : Mm_utils.desired_quote) ->
                  let size_ahead = Book.get_volume_at book q.price side in
                  let fp = Order_book.L3FillProb.estimate ~size_ahead ~abs_inv
                    ~adj_ticks:params.l3_adj_ticks ~adj_max:params.l3_adj_max in
                  fp >= params.min_fill_prob
                ) quotes
              in

              let scale_sizes scale quotes =
                if scale >= 1.0 then quotes
                else List.filter_map (fun (q : Mm_utils.desired_quote) ->
                  let sz = int_of_float (float_of_int q.size *. scale) in
                  if sz > 0 then Some { q with Mm_utils.size = sz } else None
                ) quotes
              in

              let desired_bids =
                if (final_level = Defend || final_level = Reduce || is_toxic_bid) && position > 0 then []
                else if not inv_state.Mm_utils.bid_ok then []
                else if final_level = Reduce && position < 0 then
                  let competitive_bid = min best_ask (bid_fair + params.tick_size) in
                  [{ Mm_utils.price = competitive_bid; size = params.quote_size }]
                else
                  let raw = Mm_utils.DepthProfile.desired_quotes dp ~fair_price:bid_fair ~best_price:best_bid ~oi_dev ~side:Buy in
                  raw |> filter_by_exec_prob Buy |> scale_sizes bid_scale
              in

              let desired_asks =
                if (final_level = Defend || final_level = Reduce || is_toxic_ask) && position < 0 then []
                else if not inv_state.Mm_utils.ask_ok then []
                else if final_level = Reduce && position > 0 then
                  let competitive_ask = max best_bid (ask_fair - params.tick_size) in
                  [{ Mm_utils.price = competitive_ask; size = params.quote_size }]
                else
                  let raw = Mm_utils.DepthProfile.desired_quotes dp ~fair_price:ask_fair ~best_price:best_ask ~oi_dev ~side:Sell in
                  raw |> filter_by_exec_prob Sell |> scale_sizes ask_scale
              in
              (desired_bids, desired_asks)
        in

        let active_bids = List.filter_map (fun (id, side, p, sz) ->
          if side = Buy then Some { Mm_utils.id; price = p; size = sz } else None
        ) state.active_orders in
        let active_asks = List.filter_map (fun (id, side, p, sz) ->
          if side = Sell then Some { Mm_utils.id; price = p; size = sz } else None
        ) state.active_orders in

        let raw_actions = Mm_utils.reconcile active_bids desired_bids Buy
                        @ Mm_utils.reconcile active_asks desired_asks Sell in

        let (concrete_actions, next_active_orders, next_id) =
          apply_actions state.active_orders state.next_order_id raw_actions
        in

        let next_state = {
          state with
          active_orders = next_active_orders;
          next_order_id = next_id;
          sl_level = final_level;
          sl_ref_price = next_ref_price;
          sl_breach_start_time = next_breach_time;
          abs_state = next_abs_state;
        } in
        (next_state, concrete_actions)
      end
end
