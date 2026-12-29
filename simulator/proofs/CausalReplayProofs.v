From Coq Require Import ZArith Bool List Lia.
Require Import proofs.Models.
Require Import proofs.MachineInt.
Require Import proofs.TreeBook.
Require Import proofs.TotalEngine.
Require Import proofs.CausalScheduler.
Require Import proofs.CausalSchedulerProofs.
Require Import proofs.CausalReplay.

Import ListNotations.
Open Scope Z_scope.

(* ========================================================================= *)
(* 1. Audit completeness & consistency                                       *)
(* ========================================================================= *)

Theorem replay_step_audit_complete :
  forall engine_id item status audits_rev,
  let '(audits', authorized) := replay_step_audit engine_id item status audits_rev in
  exists entry,
    audits' = entry :: audits_rev /\
    List.length audits' = S (List.length audits_rev) /\
    entry.(audit_occ_id) = item.(sched_occ_id) /\
    entry.(audit_engine_id) = engine_id /\
    entry.(audit_order_id) = item.(sched_payload).(order_val).(id) /\
    entry.(audit_action_type) = item.(sched_payload).(event_type_val) /\
    entry.(audit_exch_origin_ns) = item.(sched_exch_origin_ns) /\
    entry.(audit_t_obs) = item.(sched_origin_obs_ns) /\
    entry.(audit_last_seen_seq) = item.(sched_seq_exch) /\
    entry.(audit_t_exch_arr) = item.(sched_deliver_ns) /\
    (entry.(audit_conflict), entry.(audit_authorized)) =
      classify_action_conflict item.(sched_payload) status /\
    authorized = entry.(audit_authorized).
Proof.
  intros engine_id item status audits_rev.
  unfold replay_step_audit, audit_action_step.
  destruct (classify_action_conflict (sched_payload item) status) as [c app] eqn:Ec.
  cbn [fst snd].
  eexists.
  repeat split; try reflexivity.
Qed.

(* ========================================================================= *)
(* 2. Cancellation race correctness                                          *)
(* ========================================================================= *)

Lemma is_cancel_supported : forall ev,
  is_cancel_event ev = true ->
  is_supported_strategy_action ev = true.
Proof.
  intros ev Hc. destruct ev; try discriminate; reflexivity.
Qed.

Theorem filled_order_cannot_cancel : forall msg fqty,
  is_cancel_event msg.(event_type_val) = true ->
  (msg.(event_type_val) = Cancel -> 0 < msg.(order_val).(size)) ->
  0 < fqty ->
  classify_action_conflict msg (LifeFilled fqty) =
  (Some (TooLateToCancel msg.(order_val).(id) fqty), false).
Proof.
  intros msg fqty Hc Hpos Hf.
  unfold classify_action_conflict.
  destruct (event_type_val msg) eqn:Hev; try discriminate.
  - cbn.
    assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; apply Hpos; reflexivity).
    rewrite Hgt.
    destruct (0 <? fqty) eqn:Hlt; [reflexivity | rewrite Z.ltb_ge in Hlt; lia].
  - cbn.
    destruct (0 <? fqty) eqn:Hlt; [reflexivity | rewrite Z.ltb_ge in Hlt; lia].
Qed.

Theorem cancelled_order_cannot_cancel : forall msg,
  is_cancel_event msg.(event_type_val) = true ->
  (msg.(event_type_val) = Cancel -> 0 < msg.(order_val).(size)) ->
  classify_action_conflict msg LifeCancelled =
  (Some (AlreadyCancelledOrInactive msg.(order_val).(id)), false).
Proof.
  intros msg Hc Hpos.
  unfold classify_action_conflict.
  destruct (event_type_val msg) eqn:Hev; try discriminate.
  - cbn.
    assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; apply Hpos; reflexivity).
    rewrite Hgt. reflexivity.
  - reflexivity.
Qed.

Theorem unknown_order_cannot_cancel : forall msg,
  is_cancel_event msg.(event_type_val) = true ->
  (msg.(event_type_val) = Cancel -> 0 < msg.(order_val).(size)) ->
  classify_action_conflict msg LifeNotSubmitted =
  (Some (UnknownOrderId msg.(order_val).(id)), false).
Proof.
  intros msg Hc Hpos.
  unfold classify_action_conflict.
  destruct (event_type_val msg) eqn:Hev; try discriminate.
  - cbn.
    assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; apply Hpos; reflexivity).
    rewrite Hgt. reflexivity.
  - reflexivity.
Qed.

Theorem partial_cancel_trimmed_spec : forall msg rem,
  msg.(event_type_val) = Cancel ->
  0 < msg.(order_val).(size) ->
  rem < msg.(order_val).(size) ->
  classify_action_conflict msg (LifeActive rem) =
  (Some (PartialCancelTrimmed msg.(order_val).(id) msg.(order_val).(size) rem), true).
Proof.
  intros msg rem Hev Hpos Hlt.
  unfold classify_action_conflict.
  rewrite Hev. cbn.
  assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; exact Hpos).
  rewrite Hgt.
  destruct (rem <? size (order_val msg)) eqn:E; [reflexivity|].
  rewrite Z.ltb_ge in E. lia.
Qed.

Theorem non_cancel_action_applied : forall msg status,
  msg.(event_type_val) = Submit ->
  0 < msg.(order_val).(size) ->
  (forall rem, status <> LifeActive rem) ->
  classify_action_conflict msg status = (None, true).
Proof.
  intros msg status Hsub Hpos Hndup.
  unfold classify_action_conflict.
  rewrite Hsub. cbn.
  assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; exact Hpos).
  rewrite Hgt.
  destruct status; try reflexivity.
  exfalso. exact (Hndup remaining eq_refl).
Qed.

Theorem duplicate_submit_rejected : forall msg rem,
  msg.(event_type_val) = Submit ->
  0 < msg.(order_val).(size) ->
  classify_action_conflict msg (LifeActive rem) =
  (Some (DuplicateOrderId msg.(order_val).(id)), false).
Proof.
  intros msg rem Hsub Hpos.
  unfold classify_action_conflict.
  rewrite Hsub. cbn.
  assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; exact Hpos).
  rewrite Hgt. reflexivity.
Qed.

Theorem negative_cancel_rejected : forall msg status,
  msg.(event_type_val) = Cancel ->
  msg.(order_val).(size) <= 0 ->
  classify_action_conflict msg status =
  (Some (InvalidQuantity msg.(order_val).(id) msg.(order_val).(size)), false).
Proof.
  intros msg status Hc Hle.
  unfold classify_action_conflict.
  rewrite Hc. cbn.
  assert (Hleb : (size (order_val msg) <=? 0) = true) by (apply Z.leb_le; exact Hle).
  rewrite Hleb. reflexivity.
Qed.

Theorem wrong_price_cancel_rejected : forall msg,
  is_cancel_event msg.(event_type_val) = true ->
  (msg.(event_type_val) = Cancel -> 0 < msg.(order_val).(size)) ->
  classify_action_conflict msg LifeSidePriceMismatch =
  (Some (OrderSidePriceMismatch msg.(order_val).(id)), false).
Proof.
  intros msg Hc Hpos.
  unfold classify_action_conflict.
  destruct (event_type_val msg) eqn:Hev; try discriminate.
  - cbn.
    assert (Hgt : (size (order_val msg) <=? 0) = false) by (apply Z.leb_gt; apply Hpos; reflexivity).
    rewrite Hgt. reflexivity.
  - reflexivity.
Qed.

Theorem unsupported_action_rejected : forall msg status,
  is_supported_strategy_action msg.(event_type_val) = false ->
  classify_action_conflict msg status = (Some (UnsupportedAction msg.(order_val).(id)), false).
Proof.
  intros msg status Hunsup.
  unfold classify_action_conflict.
  rewrite Hunsup. reflexivity.
Qed.

(* ========================================================================= *)
(* 3. Composition with the guarded matching book                             *)
(* ========================================================================= *)

Theorem causal_market_step_preserves_safe_book : forall tb msg,
  SafeTreeBook tb ->
  SafeTreeBook (fst (fst (causal_market_step tb msg))).
Proof.
  intros tb msg Hsafe.
  unfold causal_market_step.
  exact (tree_safe_step_valid tb msg Hsafe).
Qed.

Fixpoint causal_market_run (tb : tree_book) (msgs : list message) : tree_book :=
  match msgs with
  | [] => tb
  | m :: ms => causal_market_run (fst (fst (causal_market_step tb m))) ms
  end.

Theorem causal_market_run_preserves_safe_book : forall msgs tb,
  SafeTreeBook tb ->
  SafeTreeBook (causal_market_run tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hsafe.
  - exact Hsafe.
  - cbn [causal_market_run].
    apply IH.
    apply causal_market_step_preserves_safe_book.
    exact Hsafe.
Qed.

Theorem composed_causal_run_safe_and_complete :
  forall engine_id evs st,
  SafeTreeBook st.(rs_book) ->
  List.length st.(rs_audits_rev) = st.(rs_action_count) ->
  let st' := composed_causal_run engine_id st evs in
  SafeTreeBook st'.(rs_book) /\
  List.length st'.(rs_audits_rev) = st'.(rs_action_count).
Proof.
  intros engine_id evs.
  induction evs as [|ev rest IH]; intros st Hsafe Hlen.
  - cbn [composed_causal_run]. split; assumption.
  - cbn [composed_causal_run].
    apply IH.
    + destruct ev as [msg | item status]; cbn [composed_causal_step].
      * destruct (causal_market_step (rs_book st) msg) as [[tb' d] acc] eqn:Em.
        cbn [rs_book].
        pose proof (causal_market_step_preserves_safe_book (rs_book st) msg Hsafe) as Hs.
        rewrite Em in Hs. exact Hs.
      * destruct (replay_step_audit engine_id item status (rs_audits_rev st)) as [audits' auth].
        exact Hsafe.
    + destruct ev as [msg | item status]; cbn [composed_causal_step].
      * destruct (causal_market_step (rs_book st) msg) as [[tb' d] acc].
        exact Hlen.
      * unfold replay_step_audit.
        destruct (audit_action_step engine_id item status) as [entry auth].
        cbn [rs_audits_rev rs_action_count List.length].
        lia.
Qed.

(* ========================================================================= *)
(* 4. Zero-latency equivalence                                               *)
(* ========================================================================= *)

Lemma safe_add_ns_zero : forall base,
  safe_add_ns base 0 =
  if andb (0 <=? base) (MachineInt.max_int <? base) then MachineInt.max_int
  else base.
Proof.
  intro base.
  unfold safe_add_ns.
  cbn [Z.max].
  rewrite Z.sub_0_r, Z.add_0_r.
  reflexivity.
Qed.

Theorem zero_delay_feed_immediate : forall {F A : Type}
  (st st' : sched_state F A) (t_exch seq_exch t_obs : Z) (p : F),
  st.(preserve_feed_order) = false ->
  t_exch <= MachineInt.max_int ->
  schedule_feed_delay st t_exch 0 seq_exch p = Some (st', t_obs) ->
  t_obs = t_exch.
Proof.
  intros F A st st' t_exch seq_exch t_obs p Hpres Hmax H.
  unfold schedule_feed_delay in H.
  change (0 <? 0) with false in H. cbn [orb] in H.
  destruct (MachineInt.max_int <? t_exch) eqn:Hgt; [discriminate|].
  rewrite safe_add_ns_zero in H.
  rewrite Hgt, andb_false_r in H.
  unfold schedule_feed_at in H.
  rewrite Z.ltb_irrefl in H.
  rewrite Hpres in H. cbn in H.
  injection H as _ <-.
  reflexivity.
Qed.

Theorem zero_delay_ordered_feed_immediate : forall {F A : Type}
  (st st' : sched_state F A) (t_exch seq_exch t_obs : Z) (p : F),
  t_exch <= MachineInt.max_int ->
  match st.(last_feed_deliver_ns) with
  | Some prev => prev <= t_exch
  | None => True
  end ->
  schedule_feed_delay st t_exch 0 seq_exch p = Some (st', t_obs) ->
  t_obs = t_exch.
Proof.
  intros F A st st' t_exch seq_exch t_obs p Hmax Hmono H.
  unfold schedule_feed_delay in H.
  change (0 <? 0) with false in H. cbn [orb] in H.
  destruct (MachineInt.max_int <? t_exch) eqn:Hgt; [discriminate|].
  rewrite safe_add_ns_zero in H.
  rewrite Hgt, andb_false_r in H.
  unfold schedule_feed_at in H.
  rewrite Z.ltb_irrefl in H.
  destruct (preserve_feed_order st).
  - destruct (last_feed_deliver_ns st) as [prev|].
    + injection H as _ <-. lia.
    + injection H as _ <-. reflexivity.
  - injection H as _ <-. reflexivity.
Qed.

Theorem zero_delay_action_immediate : forall {F A : Type}
  (st st' : sched_state F A) (t_e t_o t_arr : Z) (p : A),
  t_e <= t_o ->
  t_o <= MachineInt.max_int ->
  schedule_action_delay st t_e t_o 0 0 p = Some (st', t_arr) ->
  t_arr = t_o.
Proof.
  intros F A st st' t_e t_o t_arr p Hle Hmax H.
  unfold schedule_action_delay in H.
  destruct (orb (orb (0 <? 0) (0 <? 0)) (orb (t_o <? t_e) (MachineInt.max_int <? t_o))) eqn:Hbad;
    [discriminate|].
  apply orb_false_elim in Hbad as [_ Hbad2].
  apply orb_false_elim in Hbad2 as [_ Hgt].
  repeat (rewrite safe_add_ns_zero in H || rewrite Hgt in H || rewrite andb_false_r in H).
  unfold schedule_action_at in H.
  destruct (negb (andb (t_e <=? t_o)
                       (andb (t_o <=? t_o)
                             (andb (t_o <=? t_o) (t_o <=? t_o))))) eqn:Hok;
    [discriminate|].
  injection H as _ <-.
  reflexivity.
Qed.
