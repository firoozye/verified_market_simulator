open Models
open Vms_engine
open Vms_shell

let () =
  (* 1. Same-time action ordering: submit then cancel at identical t_obs & last_seen_seq *)
  let st0 =
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.L3
      ~feed_latency:(Latency_scheduler.Deterministic 0)
      ~order_latency:(Latency_scheduler.Deterministic 100)
      ~seed:1
      ()
  in
  let st0, t_a1 = Latency_scheduler.schedule_action st0 ~t_exch:1000 ~t_obs:1000 ~last_seen_seq:5 "submit" in
  let st0, t_a2 = Latency_scheduler.schedule_action st0 ~t_exch:1000 ~t_obs:1000 ~last_seen_seq:5 "cancel" in
  assert (t_a1 = 1100 && t_a2 = 1100);
  let ready_acts, _ = Latency_scheduler.pop_ready_actions st0 ~up_to_exch_ns:1100 in
  assert (List.map (fun (x : string Latency_scheduler.scheduled) -> x.payload) ready_acts = [ "submit"; "cancel" ]);

  (* 2. Ordered feed preservation under random delays *)
  let st_ord =
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.EventL2
      ~feed_latency:(Latency_scheduler.Uniform { min_ns = 0; max_ns = 5000 })
      ~order_latency:(Latency_scheduler.Deterministic 0)
      ~preserve_feed_order:true
      ~seed:9
      ()
  in
  let st_ord, t1 = Latency_scheduler.schedule_feed st_ord ~t_exch:1000 ~seq_exch:1 "seq1" in
  let st_ord, t2 = Latency_scheduler.schedule_feed st_ord ~t_exch:1001 ~seq_exch:2 "seq2" in
  let st_ord, t3 = Latency_scheduler.schedule_feed st_ord ~t_exch:1002 ~seq_exch:3 "seq3" in
  assert (t1 <= t2 && t2 <= t3);
  let f_ready, _ = Latency_scheduler.pop_ready_feeds st_ord ~up_to_obs_ns:t3 in
  assert (List.map (fun (x : string Latency_scheduler.scheduled) -> x.payload) f_ready = [ "seq1"; "seq2"; "seq3" ]);

  (* 3. Stream independence: changing order latency/actions must not change feed draws *)
  let mk_sched ord_lat =
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.EventL2
      ~feed_latency:(Latency_scheduler.HawkesModulated {
        base = Latency_scheduler.Uniform { min_ns = 100; max_ns = 1000 };
        alpha = 1.0;
        beta_per_ns = 1e-6;
        gain_ns = 250.0;
      })
      ~order_latency:ord_lat
      ~seed:42
      ()
  in
  let s_a = mk_sched (Latency_scheduler.Deterministic 50) in
  let s_a = Latency_scheduler.on_exchange_event s_a ~t_exch:10_000 in
  let _, fa1 = Latency_scheduler.schedule_feed s_a ~t_exch:10_000 ~seq_exch:1 "f1" in

  let s_b =
    mk_sched (Latency_scheduler.HawkesModulated {
      base = Latency_scheduler.Exponential { mean_ns = 900.0 };
      alpha = 5.0;
      beta_per_ns = 1e-4;
      gain_ns = 9999.0;
    })
  in
  let s_b = Latency_scheduler.on_exchange_event s_b ~t_exch:10_000 in
  let s_b, _ = Latency_scheduler.schedule_action s_b ~t_exch:10_000 ~t_obs:10_000 ~last_seen_seq:1 "act" in
  let _, fb1 = Latency_scheduler.schedule_feed s_b ~t_exch:10_000 ~seq_exch:1 "f1" in
  assert (fa1 = fb1);

  (* 4. Overflow-safe timestamp addition, large Uniform (0..2s), large Hawkes, & finite validation *)
  assert (Latency_scheduler.safe_add_ns (max_int - 10) 500 = max_int);
  let st_2s =
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.EventL2
      ~feed_latency:(Latency_scheduler.Uniform { min_ns = 0; max_ns = 2_000_000_000 })
      ~order_latency:(Latency_scheduler.HawkesModulated {
        base = Latency_scheduler.Deterministic 100;
        alpha = 1e12;
        beta_per_ns = 0.0;
        gain_ns = 1e10;
      })
      ~seed:11
      ()
  in
  let d_2s = Latency_scheduler.draw_feed_latency_ns st_2s ~t_exch:1000 in
  assert (d_2s >= 0 && d_2s <= 2_000_000_000);
  let st_2s = Latency_scheduler.on_order_exchange_event st_2s ~t_exch:1000 in
  let d_hk_huge = Latency_scheduler.draw_order_latency_ns st_2s ~t_exch:1000 in
  assert (d_hk_huge = max_int);
  let bad_raised =
    try
      ignore (Latency_scheduler.create
        ~feed_view:Latency_scheduler.L3
        ~feed_latency:(Latency_scheduler.Exponential { mean_ns = Float.infinity })
        ~order_latency:(Latency_scheduler.Deterministic 0)
        ~seed:1
        ());
      false
    with Invalid_argument _ -> true
  in
  assert bad_raised;

  (* 5. Decisive fast-vs-slow cancel regression: same tape & same pre-fill cancel intent *)
  let run_cancel_scenario ~order_latency_ns =
    let eb = ref Execution_book.empty in
    let st = ref (
      Latency_scheduler.create
        ~feed_view:Latency_scheduler.L3
        ~feed_latency:(Latency_scheduler.Deterministic 0)
        ~order_latency:(Latency_scheduler.Deterministic order_latency_ns)
        ~seed:5
        ()
    ) in
    let filled_9001 = ref 0 in
    let step_market msg =
      let ready, st' = Latency_scheduler.pop_ready_actions !st ~up_to_exch_ns:msg.time_ns in
      st := st';
      List.iter (fun (act : Models.message Latency_scheduler.scheduled) ->
        match Execution_book.algo_order_remaining !eb act.payload.order.id with
        | None when act.payload.event_type = Cancel || act.payload.event_type = Delete ->
            st := Latency_scheduler.record_audit !st {
              occ_id = act.occ_id;
              engine_id = 0;
              order_id = act.payload.order.id;
              action_type = act.payload.event_type;
              exch_origin_ns = act.exch_origin_ns;
              t_obs = 1500;
              last_seen_seq_exch = act.seq_exch;
              t_exch_arr = act.deliver_ns;
              view = Latency_scheduler.L3;
              authorized = false;
              applied_to_book = false;
              conflict = Some (Latency_scheduler.TooLateToCancel {
                order_id = act.payload.order.id;
                filled_before_arrival = !filled_9001;
              });
            }
        | _ ->
            let eb', fills = Execution_book.process_new_algo_message !eb act.payload in
            eb := eb';
            List.iter (fun (r : Algo_book.executed_order_report) ->
              if r.order_id = 9001 then filled_9001 := !filled_9001 + r.filled_size
            ) fills
      ) ready;
      let eb', fills = Execution_book.process_new_market_message !eb msg in
      eb := eb';
      List.iter (fun (r : Algo_book.executed_order_report) ->
        if r.order_id = 9001 then filled_9001 := !filled_9001 + r.filled_size
      ) fills
    in
    step_market { event_type = Submit; direction = Buy; time_ns = 900; order = { id = 101; price = 10_000; size = 100 } };
    let eb_a, _ = Execution_book.process_new_algo_message !eb { event_type = Submit; direction = Buy; time_ns = 1000; order = { id = 9001; price = 10_000; size = 100 } } in
    eb := eb_a;
    step_market { event_type = Submit; direction = Buy; time_ns = 1100; order = { id = 102; price = 10_000; size = 100 } };
    (* Strategy sends Cancel(9001) at t_obs=1500 BEFORE the fills at 1900/2000 *)
    let cancel_msg = { event_type = Cancel; direction = Buy; time_ns = 1500; order = { id = 9001; price = 10_000; size = 100 } } in
    let st', _ = Latency_scheduler.schedule_action !st ~t_exch:1500 ~t_obs:1500 ~last_seen_seq:2 cancel_msg in
    st := st';
    step_market { event_type = ExecuteVisible; direction = Buy; time_ns = 1900; order = { id = 101; price = 10_000; size = 100 } };
    step_market { event_type = ExecuteVisible; direction = Buy; time_ns = 2000; order = { id = 102; price = 10_000; size = 100 } };
    (* Flush any remaining delayed actions at t_exch = 3000 *)
    step_market { event_type = Cancel; direction = Buy; time_ns = 3000; order = { id = 999999; price = 10_000; size = 1 } };
    (!filled_9001, Latency_scheduler.audit_log !st)
  in
  let filled_fast, audits_fast = run_cancel_scenario ~order_latency_ns:100 in
  assert (filled_fast = 0);
  assert (audits_fast = []);
  let filled_slow, audits_slow = run_cancel_scenario ~order_latency_ns:900 in
  assert (filled_slow = 100);
  assert (List.length audits_slow = 1);
  (match (List.hd audits_slow).conflict with
   | Some (Latency_scheduler.TooLateToCancel { order_id = 9001; filled_before_arrival = 100 }) -> ()
   | _ -> assert false);

  (* 6. Zero-delay L3 parity on book state and fills vs. direct Execution_book *)
  let m1 = { event_type = Submit; direction = Buy; time_ns = 100; order = { id = 11; price = 5000; size = 50 } } in
  let m2 = { event_type = Submit; direction = Sell; time_ns = 200; order = { id = 12; price = 5010; size = 40 } } in
  let a1 = { event_type = Submit; direction = Buy; time_ns = 200; order = { id = 901; price = 5000; size = 25 } } in
  let m3 = { event_type = ExecuteVisible; direction = Buy; time_ns = 300; order = { id = 11; price = 5000; size = 50 } } in
  let m4 = { event_type = Cancel; direction = Sell; time_ns = 400; order = { id = 12; price = 5010; size = 10 } } in

  let eb_ref = Execution_book.empty in
  let eb_ref, _ = Execution_book.process_new_market_message eb_ref m1 in
  let eb_ref, _ = Execution_book.process_new_market_message eb_ref m2 in
  let eb_ref, f_ref1 = Execution_book.process_new_algo_message eb_ref a1 in
  let eb_ref, f_ref2 = Execution_book.process_new_market_message eb_ref m3 in
  let eb_ref, _ = Execution_book.process_new_market_message eb_ref m4 in

  let eb_sim = ref Execution_book.empty in
  let st_z = ref (
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.L3
      ~feed_latency:(Latency_scheduler.Deterministic 0)
      ~order_latency:(Latency_scheduler.Deterministic 0)
      ~seed:0
      ()
  ) in
  let fills_sim = ref [] in
  let step_zero msg opt_algo =
    let eb', mf = Execution_book.process_new_market_message !eb_sim msg in
    eb_sim := eb';
    fills_sim := !fills_sim @ mf;
    let st', t_obs = Latency_scheduler.schedule_feed !st_z ~t_exch:msg.time_ns ~seq_exch:1 msg in
    assert (t_obs = msg.time_ns);
    let ready_f, st'' = Latency_scheduler.pop_ready_feeds st' ~up_to_obs_ns:msg.time_ns in
    st_z := st'';
    assert (List.length ready_f = 1);
    (match opt_algo with
     | Some act ->
         let st3, t_arr = Latency_scheduler.schedule_action !st_z ~t_exch:msg.time_ns ~t_obs ~last_seen_seq:1 act in
         assert (t_arr = msg.time_ns);
         let ready_a, st4 = Latency_scheduler.pop_ready_actions st3 ~up_to_exch_ns:msg.time_ns in
         st_z := st4;
         List.iter (fun (item : Models.message Latency_scheduler.scheduled) ->
           let eb'', af = Execution_book.process_new_algo_message !eb_sim item.payload in
           eb_sim := eb'';
           fills_sim := !fills_sim @ af
         ) ready_a
     | None -> ())
  in
  step_zero m1 None;
  step_zero m2 (Some a1);
  step_zero m3 None;
  step_zero m4 None;
  assert (Market_book.get_top_n_levels !eb_sim.market_book 5 = Market_book.get_top_n_levels eb_ref.market_book 5);
  assert (!fills_sim = (f_ref1 @ f_ref2));

  (* 7. Equal-time feed provenance: seq 41 and seq 42 both due at t_obs=1000.
        pop_ready_feeds must NOT pre-advance last_delivered_seq_exch to 42;
        per-frame ack_feed_delivery must tag response to 41 with 41. *)
  let st_tie =
    Latency_scheduler.create
      ~feed_view:Latency_scheduler.L3
      ~feed_latency:(Latency_scheduler.Deterministic 0)
      ~order_latency:(Latency_scheduler.Deterministic 50)
      ~seed:7
      ()
  in
  assert (Latency_scheduler.last_delivered_seq_exch st_tie = None);
  let st_tie, _ = Latency_scheduler.schedule_feed st_tie ~t_exch:1000 ~seq_exch:0 "seq0" in
  let ready0, st_tie = Latency_scheduler.pop_ready_feeds st_tie ~up_to_obs_ns:1000 in
  assert (List.length ready0 = 1);
  assert (Latency_scheduler.last_delivered_seq_exch st_tie = None);
  let st_tie = Latency_scheduler.ack_feed_delivery st_tie ~seq_exch:0 in
  assert (Latency_scheduler.last_delivered_seq_exch st_tie = Some 0);

  let st_tie, _ = Latency_scheduler.schedule_feed st_tie ~t_exch:1000 ~seq_exch:41 "seq41" in
  let st_tie, _ = Latency_scheduler.schedule_feed st_tie ~t_exch:1000 ~seq_exch:42 "seq42" in
  let ready_tie, st_tie = Latency_scheduler.pop_ready_feeds st_tie ~up_to_obs_ns:1000 in
  assert (List.length ready_tie = 2);
  assert (Latency_scheduler.last_delivered_seq_exch st_tie = Some 0);
  let f41 = List.nth ready_tie 0 in
  let f42 = List.nth ready_tie 1 in
  let st_tie = Latency_scheduler.ack_feed_delivery st_tie ~seq_exch:f41.seq_exch in
  let act41 = { event_type = Submit; direction = Buy; time_ns = 1000; order = { id = 7001; price = 10_000; size = 50 } } in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:f41.exch_origin_ns ~t_obs:1000 act41 in
  let st_tie = Latency_scheduler.ack_feed_delivery st_tie ~seq_exch:f42.seq_exch in
  let act42 = { event_type = Cancel; direction = Buy; time_ns = 1000; order = { id = 7001; price = 10_000; size = 80 } } in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:f42.exch_origin_ns ~t_obs:1000 act42 in
  let acts_tie, st_tie = Latency_scheduler.pop_ready_actions st_tie ~up_to_exch_ns:1050 in
  assert (List.length acts_tie = 2);
  let a_first = List.nth acts_tie 0 in
  let a_second = List.nth acts_tie 1 in
  assert (a_first.seq_exch = 41 && a_second.seq_exch = 42);
  assert (a_first.occ_id <> a_second.occ_id);
  assert (a_first.occ_id = 3 && a_second.occ_id = 4);

  (* 8. Complete audit retention + PartialCancelTrimmed against real remaining qty *)
  let eb_aud = ref Execution_book.empty in
  let e1, auth1 = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_first (Latency_scheduler.LifeNotSubmitted) in
  assert auth1;
  let eb_after_sub, _ = Execution_book.process_new_algo_message !eb_aud a_first.payload in
  eb_aud := eb_after_sub;
  let st_tie = Latency_scheduler.commit_action_audit st_tie e1 ~applied_to_book:true in
  let rem_opt = Execution_book.algo_order_remaining !eb_aud 7001 in
  assert (rem_opt = Some 50);
  let e2, auth2 = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_second (Latency_scheduler.LifeActive 50) in
  assert auth2;
  let eb_after_cxl, _, outcome_cxl = Execution_book.process_new_algo_message_with_outcome !eb_aud a_second.payload in
  eb_aud := eb_after_cxl;
  assert (Execution_book.algo_order_remaining !eb_aud 7001 = None);
  let applied_cxl = match outcome_cxl with Execution_book.AlgoApplied { cancelled_qty = 50; _ } -> true | _ -> false in
  assert applied_cxl;
  let st_tie = Latency_scheduler.commit_action_audit st_tie e2 ~applied_to_book:applied_cxl in

  (* 9. Unsupported action, invalid negative/zero qty, duplicate active ID, and wrong-price cancel *)
  let act_unsup = { event_type = ExecuteVisible; direction = Buy; time_ns = 1000; order = { id = 7002; price = 10_000; size = 10 } } in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 act_unsup in
  let act_zero_sub = { event_type = Submit; direction = Buy; time_ns = 1000; order = { id = 7003; price = 10_000; size = 0 } } in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 act_zero_sub in
  let more_acts, st_tie = Latency_scheduler.pop_ready_actions st_tie ~up_to_exch_ns:1050 in
  assert (List.length more_acts = 2);
  let a_unsup = List.nth more_acts 0 in
  let a_zero = List.nth more_acts 1 in
  let e_unsup, auth_unsup = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_unsup Latency_scheduler.LifeNotSubmitted in
  assert (not auth_unsup);
  let st_tie = Latency_scheduler.commit_action_audit st_tie e_unsup ~applied_to_book:false in
  let e_zero, auth_zero = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_zero Latency_scheduler.LifeNotSubmitted in
  assert (not auth_zero);
  let eb_zero, _, outcome_zero = Execution_book.process_new_algo_message_with_outcome !eb_aud a_zero.payload in
  eb_aud := eb_zero;
  assert (outcome_zero = Execution_book.AlgoNoOp);
  let st_tie = Latency_scheduler.commit_action_audit st_tie e_zero ~applied_to_book:false in

  (* Duplicate active Submit, negative Cancel, and wrong-price Cancel *)
  let act_7004 = { event_type = Submit; direction = Buy; time_ns = 1000; order = { id = 7004; price = 10_000; size = 50 } } in
  let eb_7004, _, out_7004 = Execution_book.process_new_algo_message_with_outcome !eb_aud act_7004 in
  eb_aud := eb_7004;
  assert (out_7004 <> Execution_book.AlgoNoOp);
  assert (Execution_book.algo_resting_order_count !eb_aud = 1);
  (* Second identical Submit must be rejected by both classifier and Execution_book *)
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 act_7004 in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 { event_type = Cancel; direction = Buy; time_ns = 1000; order = { id = 7004; price = 10_000; size = -10 } } in
  let st_tie, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 { event_type = Cancel; direction = Buy; time_ns = 1000; order = { id = 7004; price = 10_100; size = 80 } } in
  let edge_acts, st_tie = Latency_scheduler.pop_ready_actions st_tie ~up_to_exch_ns:1050 in
  assert (List.length edge_acts = 3);
  let a_dup = List.nth edge_acts 0 in
  let a_neg = List.nth edge_acts 1 in
  let a_wp = List.nth edge_acts 2 in
  let e_dup, auth_dup = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_dup (Latency_scheduler.LifeActive 50) in
  assert (not auth_dup);
  assert (e_dup.conflict = Some (Latency_scheduler.DuplicateOrderId { order_id = 7004 }));
  let eb_dup, _, out_dup = Execution_book.process_new_algo_message_with_outcome !eb_aud a_dup.payload in
  eb_aud := eb_dup;
  assert (out_dup = Execution_book.AlgoNoOp);
  assert (Execution_book.algo_resting_order_count !eb_aud = 1);
  let st_tie = Latency_scheduler.commit_action_audit st_tie e_dup ~applied_to_book:false in

  let e_neg, auth_neg = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_neg (Latency_scheduler.LifeActive 50) in
  assert (not auth_neg);
  assert (e_neg.conflict = Some (Latency_scheduler.InvalidQuantity { order_id = 7004; qty = -10 }));
  let eb_neg, _, out_neg = Execution_book.process_new_algo_message_with_outcome !eb_aud a_neg.payload in
  eb_aud := eb_neg;
  assert (out_neg = Execution_book.AlgoNoOp);
  assert (Execution_book.algo_order_remaining !eb_aud 7004 = Some 50);
  let st_tie = Latency_scheduler.commit_action_audit st_tie e_neg ~applied_to_book:false in

  let e_wp, auth_wp = Latency_scheduler.authorize_action st_tie ~engine_id:0 a_wp Latency_scheduler.LifeSidePriceMismatch in
  assert (not auth_wp);
  assert (e_wp.conflict = Some (Latency_scheduler.OrderSidePriceMismatch { order_id = 7004 }));
  let eb_wp, _, out_wp = Execution_book.process_new_algo_message_with_outcome !eb_aud a_wp.payload in
  eb_aud := eb_wp;
  assert (out_wp = Execution_book.AlgoNoOp);
  assert (Execution_book.algo_order_remaining !eb_aud 7004 = Some 50);
  let st_tie = Latency_scheduler.commit_action_audit st_tie e_wp ~applied_to_book:false in

  let full_aud = Latency_scheduler.full_audit_log st_tie in
  assert (List.length full_aud = 7);
  let aud0 = List.nth full_aud 0 in
  let aud1 = List.nth full_aud 1 in
  let aud2 = List.nth full_aud 2 in
  let aud3 = List.nth full_aud 3 in
  assert (aud0.occ_id = 3 && aud0.authorized && aud0.applied_to_book && aud0.conflict = None);
  assert (aud1.occ_id = 4 && aud1.authorized && aud1.applied_to_book);
  assert (aud1.conflict = Some (Latency_scheduler.PartialCancelTrimmed { order_id = 7001; requested_cancel = 80; remaining = 50 }));
  assert (aud2.occ_id = 5 && not aud2.authorized && not aud2.applied_to_book);
  assert (aud2.conflict = Some (Latency_scheduler.UnsupportedAction { order_id = 7002 }));
  assert (aud3.occ_id = 6 && not aud3.authorized && not aud3.applied_to_book);
  assert (aud3.conflict = Some (Latency_scheduler.InvalidQuantity { order_id = 7003; qty = 0 }));

  (* 10. Reordered delivery: ack 42 then 41 -> last=41, max=42 *)
  let st_reord = Latency_scheduler.ack_feed_delivery st_tie ~seq_exch:42 in
  let st_reord = Latency_scheduler.ack_feed_delivery st_reord ~seq_exch:41 in
  assert (Latency_scheduler.last_delivered_seq_exch st_reord = Some 41);
  assert (Latency_scheduler.max_delivered_seq_exch st_reord = Some 42);

  (* 11. Reusing a previously cancelled ID on Submit must be rejected *)
  let st_reuse, _ = Latency_scheduler.schedule_action_from_ack st_tie ~t_exch:1000 ~t_obs:1000 { event_type = Submit; direction = Buy; time_ns = 1000; order = { id = 7001; price = 10_000; size = 25 } } in
  let reuse_acts, _ = Latency_scheduler.pop_ready_actions st_reuse ~up_to_exch_ns:1050 in
  assert (List.length reuse_acts = 1);
  let e_reuse, auth_reuse = Latency_scheduler.authorize_action st_reuse ~engine_id:0 (List.hd reuse_acts) Latency_scheduler.LifeCancelled in
  assert (not auth_reuse);
  assert (e_reuse.conflict = Some (Latency_scheduler.DuplicateOrderId { order_id = 7001 }));

  Printf.printf "test_latency_scheduler: ALL PASSED\n"
