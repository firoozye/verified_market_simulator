open Simulator_lib.Backtest_utils
open Size_augmented_queue

let test_stride_bounds () =
  let w_t, s_t, e_t = calculate_stride_bounds 10_000 110_000 2 5 10 in
  assert (s_t = 30000);
  assert (e_t = 50000);
  assert (w_t = 30000 - (10 * 1_000_000_000));
  Printf.printf "test_stride_bounds passed!\n"

let test_pack_state_bin () =
  let buf = pack_state_bin 1 (-1) 987654321 123 456 789 1000 2000 3000 4000 500 600 in
  assert (Bytes.length buf = 82);
  assert (Bytes.get_uint8 buf 0 = 1);
  assert (Bytes.get_int8 buf 1 = -1);
  assert (Bytes.get_int64_le buf 2 = 987654321L);
  assert (Bytes.get_int64_le buf 10 = 123L);
  assert (Bytes.get_int64_le buf 18 = 456L);
  assert (Bytes.get_int64_le buf 26 = 789L);
  assert (Bytes.get_int64_le buf 34 = 1000L);
  assert (Bytes.get_int64_le buf 42 = 2000L);
  assert (Bytes.get_int64_le buf 50 = 3000L);
  assert (Bytes.get_int64_le buf 58 = 4000L);
  assert (Bytes.get_int64_le buf 66 = 500L);
  assert (Bytes.get_int64_le buf 74 = 600L);
  Printf.printf "test_pack_state_bin passed!\n"

let test_pack_fill_bin () =
  let buf = pack_fill_bin true 999 150 10000 in
  assert (Bytes.length buf = 25);
  assert (Bytes.get_uint8 buf 0 = 1);
  assert (Bytes.get_int64_le buf 1 = 999L);
  assert (Bytes.get_int64_le buf 9 = 150L);
  assert (Bytes.get_int64_le buf 17 = 10000L);
  Printf.printf "test_pack_fill_bin passed!\n"

let test_size_augmented_queue () =
  Random.init 42;
  let q_tree = ref empty0 in
  let q_ref = ref [] in
  let active_ids = ref [] in
  
  for step = 1 to 20_000 do
    let action = Random.int 3 in
    if action = 0 || !active_ids = [] then (
      (* Enqueue *)
      let oid = Random.int 100_000_000 in
      let sz = 1 + Random.int 100 in
      if not (List.mem oid !active_ids) then (
        q_tree := enqueue oid sz !q_tree;
        q_ref := !q_ref @ [(oid, sz)];
        active_ids := oid :: !active_ids
      )
    ) else if action = 1 then (
      (* Cancel *)
      let idx = Random.int (List.length !active_ids) in
      let oid = List.nth !active_ids idx in
      let rec get_sz = function
        | [] -> 0
        | (id, sz) :: _ when id = oid -> sz
        | _ :: rest -> get_sz rest
      in
      let current_sz = get_sz !q_ref in
      if current_sz > 0 then (
        let is_full = Random.bool () || current_sz = 1 in
        let remove_qty = if is_full then current_sz else 1 + Random.int current_sz in
        
        let ((tree_next, tree_delta), tree_pos) = cancel oid remove_qty is_full !q_tree in
        
        let rec ref_cancel_helper acc_list acc_sz = function
          | [] -> (!q_ref, 0, 0)
          | (id, sz) :: rest ->
              if id = oid then
                let delta = -remove_qty in
                if is_full then
                  (acc_list @ rest, delta, acc_sz)
                else
                  (acc_list @ [(id, sz - remove_qty)] @ rest, delta, acc_sz)
              else
                ref_cancel_helper (acc_list @ [(id, sz)]) (acc_sz + sz) rest
        in
        let (ref_next, ref_delta, ref_pos) = ref_cancel_helper [] 0 !q_ref in
        
        assert (tree_delta = ref_delta);
        assert (tree_pos = ref_pos);
        
        q_tree := tree_next;
        q_ref := ref_next;
        if is_full then
          active_ids := List.filter (fun id -> id <> oid) !active_ids
      )
    ) else (
      (* Get Position / Query *)
      let oid = if Random.bool () && !active_ids <> [] then
                  List.nth !active_ids (Random.int (List.length !active_ids))
                else
                  Random.int 100_000_000
      in
      let tree_pos = get_position oid !q_tree in
      
      let rec ref_pos_helper acc = function
        | [] -> 0
        | (id, sz) :: rest ->
            if id = oid then acc
            else ref_pos_helper (acc + sz) rest
      in
      let rec exists = function
        | [] -> false
        | (id, _) :: rest -> id = oid || exists rest
      in
      let ref_pos = if exists !q_ref then ref_pos_helper 0 !q_ref else 0 in
      
      assert (tree_pos = ref_pos)
    )
  done;
  Printf.printf "test_size_augmented_queue passed!\n"

let test_mm_reconcile () =
  let open Simulator_lib.Mm_utils in
  let active = [
    { id = 1; price = 100; size = 10 };
    { id = 2; price = 101; size = 20 };
  ] in
  let desired = [
    { price = 100; size = 10 };
    { price = 102; size = 30 };
  ] in
  let actions = reconcile active desired Models.Buy in
  let has_cancel_2 = List.exists (function Cancel 2 -> true | _ -> false) actions in
  let has_submit_102 = List.exists (function Submit (102, 30, Models.Buy) -> true | _ -> false) actions in
  let has_action_1 = List.exists (function Cancel 1 | Modify (1, _) | Submit (100, _, _) -> true | _ -> false) actions in
  assert has_cancel_2;
  assert has_submit_102;
  assert (not has_action_1);
  Printf.printf "test_mm_reconcile passed!\n"

let test_volatility_stop () =
  let open Simulator_lib.Mm_utils in
  assert (calculate_volatility_stop 100 105 3 = true);
  assert (calculate_volatility_stop 100 102 3 = false);
  Printf.printf "test_volatility_stop passed!\n"

let test_avellaneda_stoikov () =
  let open Simulator_lib.Mm_utils.AvellanedaStoikov in
  let params = { gamma = 0.1; sigma = 2.0; kappa = 1.5; terminal_t = 100.0 } in
  let r_mid = calculate_reservation_price params ~mid:100.0 ~position:0 ~time_left:10.0 in
  let r_long = calculate_reservation_price params ~mid:100.0 ~position:5 ~time_left:10.0 in
  let r_short = calculate_reservation_price params ~mid:100.0 ~position:(-5) ~time_left:10.0 in
  assert (r_mid = 100.0);
  assert (r_long < 100.0);
  assert (r_short > 100.0);
  let (da, db) = calculate_optimal_spreads params ~time_left:10.0 in
  assert (da > 0.0);
  assert (db > 0.0);
  Printf.printf "test_avellaneda_stoikov passed!\n"

let test_exec_slicing () =
  let open Simulator_lib.Exec_utils.Slicing in
  let twap_slices = twap ~total_volume:100 ~steps:4 in
  assert (twap_slices = [25; 25; 25; 25]);
  let vwap_slices = vwap ~total_volume:1000 ~steps:2 ~volume_curve:[0.3; 0.7] in
  assert (vwap_slices = [300; 700]);
  Printf.printf "test_exec_slicing passed!\n"

let test_almgren_chriss () =
  let open Simulator_lib.Exec_utils.AlmgrenChriss in
  let params = {
    total_volume = 1000;
    total_steps = 5;
    risk_aversion = 0.1;
    temp_impact = 0.2;
    perm_impact = 0.1;
    volatility = 0.15;
  } in
  let trajectory = calculate_trajectory params in
  assert (List.length trajectory = 6);
  assert (List.nth trajectory 0 = 1000);
  assert (List.nth trajectory 5 = 0);
  let rec check_decreasing = function
    | [] | [_] -> true
    | a :: b :: rest -> a >= b && check_decreasing (b :: rest)
  in
  assert (check_decreasing trajectory);
  Printf.printf "test_almgren_chriss passed!\n"

let test_cartea_jaimungal () =
  let open Simulator_lib.Exec_utils.CarteaJaimungal in
  let params = { phi = 0.05; alpha = 0.1; lambda = 1.0 } in
  let t_pos_drift = calculate_target params ~current_pos:100 ~drift:1.0 ~time_left:10.0 in
  let t_neg_drift = calculate_target params ~current_pos:100 ~drift:(-1.0) ~time_left:10.0 in
  assert (t_pos_drift > t_neg_drift);
  Printf.printf "test_cartea_jaimungal passed!\n"

let test_trader () =
  let module TestTrader = Simulator_lib.Trader.Make(Simulator_lib.Order_book.L3Book) in
  let open TestTrader in
  let s = default_state in
  let (s1, _) = update_strategy_quotes s 1 ~position:10 ~desired_bids:[(100, 10)] ~desired_asks:[(102, 5)] in
  let (s2, _) = update_strategy_quotes s1 2 ~position:(-5) ~desired_bids:[(102, 2)] ~desired_asks:[(100, 3)] in
  let active_buys = List.filter (fun (_, side, _, _) -> side = Models.Buy) s2.active_orders in
  let active_sells = List.filter (fun (_, side, _, _) -> side = Models.Sell) s2.active_orders in
  assert (List.exists (fun (_, _, p, sz) -> p = 100 && sz = 7) active_buys);
  assert (List.exists (fun (_, _, p, sz) -> p = 102 && sz = 3) active_sells);
  Printf.printf "test_trader passed!\n"

let test_portfolio_coordinator () =
  let module StringMap = Map.Make(String) in
  let module RiskTest = Simulator_lib.Portfolio_coordinator.Make(Simulator_lib.Order_book.L3Book) in
  let open RiskTest in
  let s = default_state in
  let p = {
    decay = 0.5;
    systemic_threshold = 0.05;
    residual_threshold = 0.02;
  } in
  let prices1 = StringMap.empty |> StringMap.add "AAPL" 100 |> StringMap.add "MSFT" 200 in
  let pos1 = StringMap.empty |> StringMap.add "AAPL" 10 |> StringMap.add "MSFT" (-5) in
  let s1 = calculate_risk p s ~prices:prices1 ~positions:pos1 in
  let prices2 = StringMap.empty |> StringMap.add "AAPL" 105 |> StringMap.add "MSFT" 210 in
  let s2 = calculate_risk p s1 ~prices:prices2 ~positions:pos1 in
  let prices3 = StringMap.empty |> StringMap.add "AAPL" 110 |> StringMap.add "MSFT" 220 in
  let s3 = calculate_risk p s2 ~prices:prices3 ~positions:pos1 in
  assert (StringMap.mem "AAPL" s3.means);
  assert (StringMap.mem "MSFT" s3.means);
  assert (StringMap.mem "AAPL" s3.directives);
  assert (StringMap.mem "MSFT" s3.directives);
  Printf.printf "test_portfolio_coordinator passed!\n"

let test_l2_flat_book () =
  let open Simulator_lib.Order_book in
  let open Models in
  let book = L2FlatBook.empty in
  let msg1 = { event_type = Submit; direction = Buy; time_ns = 100; order = { id = 1; size = 100; price = 10000 } } in
  let msg2 = { event_type = Submit; direction = Sell; time_ns = 101; order = { id = 2; size = 50; price = 10010 } } in
  let book1 = L2FlatBook.process_message book msg1 in
  let book2 = L2FlatBook.process_message book1 msg2 in
  assert (L2FlatBook.get_best_bid_ask book2 = (10000, 10010));
  assert (L2FlatBook.get_volume_at book2 10000 Buy = 100);
  assert (L2FlatBook.get_volume_at book2 10010 Sell = 50);

  let msg3 = { event_type = ExecuteVisible; direction = Sell; time_ns = 102; order = { id = 2; size = 20; price = 10010 } } in
  let book3 = L2FlatBook.process_message book2 msg3 in
  assert (L2FlatBook.get_volume_at book3 10010 Sell = 30);
  
  let msg4 = { event_type = Cancel; direction = Buy; time_ns = 103; order = { id = 1; size = 0; price = 10000 } } in
  let book4 = L2FlatBook.process_message book3 msg4 in
  let (bb, _) = L2FlatBook.get_best_bid_ask book4 in
  assert (bb = 0);
  assert (L2FlatBook.get_volume_at book4 10000 Buy = 0);
  Printf.printf "test_l2_flat_book passed!\n"

let () =
  Printf.printf "Running OCaml Backtesting Orchestrator Unit Tests...\n";
  test_stride_bounds ();
  test_pack_state_bin ();
  test_pack_fill_bin ();
  test_size_augmented_queue ();
  test_mm_reconcile ();
  test_volatility_stop ();
  test_avellaneda_stoikov ();
  test_exec_slicing ();
  test_almgren_chriss ();
  test_cartea_jaimungal ();
  test_trader ();
  test_portfolio_coordinator ();
  test_l2_flat_book ();
  Printf.printf "All OCaml Orchestrator Unit Tests PASSED!\n"
