From Coq Require Import ZArith List Lia Bool.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.MachineInt.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.
Require Import proofs.SizeAugmentedQueueProofs.
Require Import proofs.TreeBook.
Require Import proofs.TreeRefinement.
Require Import proofs.UniqueSide.
Require Import proofs.ValidMessageDecider.
Require Import proofs.TotalEngine.

Import ListNotations.
Open Scope Z_scope.

Module PM := MarketBook.PriceMap.
Module OM := MarketBook.OrderMap.
Module PF := MarketBook.PriceMapFacts.
Module OF := MarketBook.OrderMapFacts.
Module SQ := SizeAugmentedQueue.

Definition BoundedLevel (lvl : tree_level) : Prop :=
  0 <= lvl.(tl_volume) <= max_int /\
  0 <= SQ.next_seq lvl.(tl_queue) <= max_int.

Definition BoundedBook (tb : tree_book) : Prop :=
  (forall p l, PM.find p tb.(tb_bids) = Some l -> BoundedLevel l) /\
  (forall p l, PM.find p tb.(tb_asks) = Some l -> BoundedLevel l) /\
  (forall oid o, OM.find oid tb.(tb_orders) = Some o ->
       0 <= o.(size) <= max_int /\ min_int < o.(price) <= max_int).

Definition NoOverflow (tb : tree_book) (msg : message) : Prop :=
  min_int < msg.(order_val).(price) <= max_int /\
  match msg.(event_type_val) with
  | Submit =>
      msg.(order_val).(size) <= max_int /\
      match PM.find msg.(order_val).(price) (tree_msg_side_map tb msg) with
      | Some l => l.(tl_volume) + msg.(order_val).(size) <= max_int /\
                  SQ.next_seq l.(tl_queue) < max_int
      | None => True
      end
  | _ => True
  end.

Lemma empty_bounded : BoundedBook tree_empty.
Proof.
  split; [|split]; intros; simpl in *; discriminate.
Qed.

Lemma no_overflow_check_correct : forall tb msg,
  BoundedBook tb ->
  (msg.(event_type_val) = Submit -> 0 <= msg.(order_val).(size)) ->
  (no_overflow_check tb msg = true <-> NoOverflow tb msg).
Proof.
  intros tb msg [Hb [Ha _]] Hsz.
  unfold no_overflow_check, NoOverflow.
  rewrite !andb_true_iff, Z.ltb_lt, Z.leb_le.
  apply and_iff_compat_l.
  destruct (event_type_val msg); try tauto.
  rewrite andb_true_iff, Z.leb_le.
  apply and_iff_compat_l.
  destruct (PM.find (price (order_val msg)) (tree_msg_side_map tb msg)) as [l|] eqn:Hf;
    [|tauto].
  assert (Hl : BoundedLevel l).
  { unfold tree_msg_side_map in Hf. destruct (direction msg).
    - exact (Hb _ _ Hf).
    - exact (Ha _ _ Hf). }
  destruct Hl as [Hvol _].
  rewrite andb_true_iff, Z.ltb_lt.
  rewrite (add_fits_correct (tl_volume l) (size (order_val msg)) Hvol (Hsz eq_refl)).
  reflexivity.
Qed.

Lemma cancel_next_seq : forall oid rq full q,
  SQ.next_seq (fst (fst (SQ.cancel oid rq full q))) = SQ.next_seq q.
Proof.
  intros oid rq full q.
  unfold SQ.cancel.
  destruct (SQ.OrderMap.find oid (SQ.id_to_seq q)); [|reflexivity].
  destruct full; reflexivity.
Qed.

Lemma sumsz_app : forall A B,
  sumsz (A ++ B) = sumsz A + sumsz B.
Proof.
  unfold sumsz. induction A as [|[[k o] s] As IH]; intro B; simpl; [lia|].
  rewrite IH. lia.
Qed.

Lemma sumsz_nonneg_of_linked : forall om L,
  linked om L ->
  (forall oid o, OM.find oid om = Some o -> 0 <= o.(size)) ->
  0 <= sumsz L.
Proof.
  intros om L Hlink Hnonneg.
  induction L as [|[[k o] s] Ls IH]; simpl; [lia|].
  assert (Hs : 0 <= s).
  { destruct (Hlink k o s (or_introl eq_refl)) as [ord [Hf <-]]. exact (Hnonneg o ord Hf). }
  assert (HLs : 0 <= sumsz Ls).
  { apply IH. intros k' o' s' Hin. exact (Hlink k' o' s' (or_intror Hin)). }
  unfold sumsz in *. lia.
Qed.

Lemma valid_tree_level_nonneg_vol : forall tb p l dir,
  ValidTreeBook tb ->
  (forall oid o, OM.find oid tb.(tb_orders) = Some o -> 0 <= o.(size)) ->
  PM.find p (match dir with Buy => tb.(tb_bids) | Sell => tb.(tb_asks) end) = Some l ->
  0 <= l.(tl_volume).
Proof.
  intros tb p l dir Hv Hnonneg Hf.
  destruct (tree_level_valid tb dir p l Hv Hf) as [[Hvq Hvol] Hvl].
  rewrite Hvol, (tree_size_sumsz _ (proj1 (proj2 Hvq))).
  apply (sumsz_nonneg_of_linked tb.(tb_orders) _ (level_linked _ _ _ (conj Hvq Hvol) Hvl) Hnonneg).
Qed.

Lemma bounded_update_side : forall tb' tb oid rq full pr dir,
  ValidTreeBook tb' ->
  (forall oid' o', OM.find oid' tb'.(tb_orders) = Some o' -> 0 <= o'.(size)) ->
  (match dir with Buy => tb'.(tb_bids) | Sell => tb'.(tb_asks) end) =
    fst (fst (tree_update_side oid rq full pr
      (match dir with Buy => tb.(tb_bids) | Sell => tb.(tb_asks) end))) ->
  0 <= rq ->
  (forall p l, PM.find p (match dir with Buy => tb.(tb_bids) | Sell => tb.(tb_asks) end) = Some l -> BoundedLevel l) ->
  forall p l, PM.find p (match dir with Buy => tb'.(tb_bids) | Sell => tb'.(tb_asks) end) = Some l -> BoundedLevel l.
Proof.
  intros tb' tb oid rq full pr dir Hv' Hnonneg Heq Hrq Hbnd p l Hf.
  rewrite Heq in Hf.
  unfold tree_update_side in Hf.
  destruct (PM.find pr (match dir with Buy => tb.(tb_bids) | Sell => tb.(tb_asks) end)) as [old_l|] eqn:Hold.
  - destruct (tree_apply_queue_reduction oid rq old_l full) as [[new_l d] sp] eqn:Hred.
    cbn [fst] in Hf.
    destruct ((tl_volume new_l >? 0) || negb (SQ.is_empty (tl_queue new_l))) eqn:Hkeep.
    + destruct (Z.eq_dec pr p) as [-> | Hneq].
      * rewrite PF.add_eq_o in Hf; [|reflexivity]. injection Hf as <-.
        assert (Hvol_nonneg : 0 <= tl_volume new_l).
        { apply (valid_tree_level_nonneg_vol tb' p new_l dir Hv' Hnonneg).
          rewrite Heq. unfold tree_update_side. rewrite Hold, Hred. cbn [fst].
          rewrite Hkeep, PF.add_eq_o; reflexivity. }
        unfold tree_apply_queue_reduction in Hred.
        destruct (SQ.cancel oid rq full (tl_queue old_l)) as [[nq dq] sq] eqn:Hcan.
        injection Hred as <- _ _.
        pose proof (Hbnd p old_l Hold) as [Hold_vol Hold_seq].
        split; [simpl in *; lia|].
        simpl tl_queue.
        replace nq with (fst (fst (SQ.cancel oid rq full (tl_queue old_l)))) by (rewrite Hcan; reflexivity).
        rewrite cancel_next_seq. exact Hold_seq.
      * rewrite PF.add_neq_o in Hf; [|exact Hneq].
        exact (Hbnd p l Hf).
    + destruct (Z.eq_dec pr p) as [-> | Hneq].
      * rewrite PF.remove_eq_o in Hf; [discriminate | reflexivity].
      * rewrite PF.remove_neq_o in Hf; [|exact Hneq].
        exact (Hbnd p l Hf).
  - cbn [fst] in Hf. exact (Hbnd p l Hf).
Qed.

Lemma tree_get_target_qty_bounds : forall tb msg oid qty full ord,
  tree_get_target_order_details tb msg = (Some oid, qty, full) ->
  OM.find oid tb.(tb_orders) = Some ord ->
  0 <= msg.(order_val).(size) ->
  0 <= ord.(size) ->
  0 <= qty <= ord.(size).
Proof.
  intros tb msg oid qty full ord Hdet Hfind Hmsz Hosz.
  unfold tree_get_target_order_details in Hdet.
  destruct (OM.find (id (order_val msg)) (tb_orders tb)) as [to|] eqn:E1.
  - injection Hdet as <- <- <-.
    rewrite Hfind in E1. injection E1 as <-.
    destruct (event_type_val msg);
      try (destruct (size ord <=? size (order_val msg)) eqn:Ecmp;
           [exact (conj Hosz (Z.le_refl _))
           | apply Z.leb_gt in Ecmp; lia]);
      exact (conj Hosz (Z.le_refl _)).
  - destruct (OM.find (- price (order_val msg)) (tb_orders tb)) as [to|] eqn:E2;
      [|discriminate].
    injection Hdet as <- <- <-.
    rewrite Hfind in E2. injection E2 as <-.
    destruct (size ord <=? size (order_val msg)) eqn:Ecmp;
      [exact (conj Hosz (Z.le_refl _))
      | apply Z.leb_gt in Ecmp; lia].
Qed.

Lemma bounded_reduce_liquidity : forall tb msg,
  ValidTreeBook tb ->
  BoundedBook tb ->
  ValidMessage (abs_book tb) msg ->
  (msg.(event_type_val) = Cancel \/ msg.(event_type_val) = Delete \/ msg.(event_type_val) = ExecuteVisible) ->
  BoundedBook (fst (tree_reduce_liquidity tb msg)).
Proof.
  intros tb msg Hv Hbnd Hvm Hev_cases.
  pose proof (tree_process_message_valid tb msg Hv Hvm) as Hv'.
  assert (Hvm_act : 0 <= size (order_val msg) /\
    match get_target_order_details (abs_book tb) msg with
    | (Some oid, _, _) =>
        exists ord, OM.find oid (abs_book tb).(orders) = Some ord /\ 0 <= ord.(size) /\ True
    | (None, _, _) => False
    end).
  { unfold ValidMessage, ValidActiveMessage in Hvm.
    destruct (event_type_val msg);
      try (exfalso; destruct Hev_cases as [H|[H|H]]; discriminate).
    all: destruct Hvm as [Hsz Htgt]; split; [exact Hsz|];
         destruct (get_target_order_details (abs_book tb) msg) as [[oid_opt qty] full];
         destruct oid_opt as [oid|]; [destruct Htgt as [ord [Hf [Hosz _]]]; exists ord; auto | exact Htgt]. }
  destruct Hvm_act as [Hsz Htgt].
  rewrite <- tree_target_abs in Htgt.
  destruct (tree_get_target_order_details tb msg) as [[oid_opt qty] full] eqn:Hdet.
  destruct oid_opt as [oid|]; [|contradiction].
  destruct Htgt as [ord [Hord [Hosz _]]].
  cbn [abs_book orders] in Hord.
  assert (Hv_red : ValidTreeBook (fst (tree_reduce_liquidity tb msg))).
  { unfold tree_process_message in Hv'.
    destruct (event_type_val msg);
      try (exfalso; destruct Hev_cases as [H|[H|H]]; discriminate);
      exact Hv'. }
  unfold tree_reduce_liquidity.
  destruct Hev_cases as [Hev | [Hev | Hev]]; rewrite Hev;
  rewrite Hdet, Hord;
  pose proof (tree_get_target_qty_bounds tb msg oid qty full ord Hdet Hord Hsz Hosz) as Hqty;
  destruct Hbnd as [Hbb [Hba Hbo]];
  pose proof (Hbo oid ord Hord) as [Hord_sz Hord_pr];
  destruct (direction msg) eqn:Hdir;
  [ destruct (tree_update_side oid qty full (price ord) (tb_bids tb)) as [[nb db] spb] eqn:Hu
  | destruct (tree_update_side oid qty full (price ord) (tb_asks tb)) as [[na da] spa] eqn:Hu
  | destruct (tree_update_side oid qty full (price ord) (tb_bids tb)) as [[nb db] spb] eqn:Hu
  | destruct (tree_update_side oid qty full (price ord) (tb_asks tb)) as [[na da] spa] eqn:Hu
  | destruct (tree_update_side oid qty full (price ord) (tb_bids tb)) as [[nb db] spb] eqn:Hu
  | destruct (tree_update_side oid qty full (price ord) (tb_asks tb)) as [[na da] spa] eqn:Hu ];
  cbn [fst].
  all: split; [|split].
  all: try exact Hbb; try exact Hba.
  - (* Cancel Buy bids *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Buy);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hbb ].
  - (* Cancel Buy orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
  - (* Cancel Sell asks *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Sell);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hba ].
  - (* Cancel Sell orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
  - (* Delete Buy bids *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Buy);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hbb ].
  - (* Delete Buy orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
  - (* Delete Sell asks *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Sell);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hba ].
  - (* Delete Sell orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
  - (* ExecuteVisible Buy bids *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Buy);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hbb ].
  - (* ExecuteVisible Buy orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
  - (* ExecuteVisible Sell asks *)
    eapply (bounded_update_side _ tb oid qty full (price ord) Sell);
      [ unfold tree_reduce_liquidity in Hv_red; rewrite Hev, Hdet, Hord, Hdir, Hu in Hv_red; exact Hv_red
      | intros oid' o' Hf'; simpl in Hf'; destruct full;
        [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
          | rewrite OF.remove_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]
        | destruct (Z.eq_dec oid oid') as [-> | Hneq];
          [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
          | rewrite OF.add_neq_o in Hf'; [exact (proj1 (proj1 (Hbo oid' o' Hf'))) | exact Hneq]]]
      | rewrite Hu; reflexivity | lia | exact Hba ].
  - (* ExecuteVisible Sell orders *)
    intros oid' o' Hf'; simpl in Hf'; destruct full;
      [ destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.remove_eq_o in Hf'; [discriminate | reflexivity]
        | rewrite OF.remove_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]
      | destruct (Z.eq_dec oid oid') as [-> | Hneq];
        [ rewrite OF.add_eq_o in Hf'; [|reflexivity]; injection Hf' as <-; simpl; lia
        | rewrite OF.add_neq_o in Hf'; [exact (Hbo oid' o' Hf') | exact Hneq]]].
Qed.

Theorem bounded_step : forall tb msg,
  ValidTreeBook tb ->
  BoundedBook tb ->
  NoOverflow tb msg ->
  ValidMessage (abs_book tb) msg ->
  BoundedBook (fst (tree_process_message tb msg)).
Proof.
  intros tb msg Hv Hbnd Hnovf Hvm.
  unfold tree_process_message.
  destruct (event_type_val msg) eqn:Hev; cbn [fst];
    try exact Hbnd;
    try (unfold tree_reduce_liquidity; rewrite Hev; exact Hbnd).
  - (* Submit *)
    unfold ValidMessage, ValidActiveMessage in Hvm. rewrite Hev in Hvm.
    destruct Hvm as [Hsz _].
    unfold NoOverflow in Hnovf. rewrite Hev in Hnovf.
    destruct Hnovf as [Hpr [Hsz_max Hlvl]].
    unfold tree_process_initial_order.
    destruct Hbnd as [Hbb [Hba Hbo]].
    split; [|split].
    + intros p' l' Hf. destruct (direction msg) eqn:Hdir; simpl in *.
      * destruct (Z.eq_dec (price (order_val msg)) p') as [Heq | Hneq].
        -- rewrite Heq in Hf. rewrite PF.add_eq_o in Hf; [|reflexivity]. injection Hf as <-.
           unfold tree_submit_level.
           unfold tree_msg_side_map in Hlvl. rewrite Hdir, Heq in Hlvl.
           destruct (PM.find p' (tb_bids tb)) as [old|] eqn:Hold.
           ++ simpl in Hlvl. destruct (Hbb p' old Hold) as [Ho1 Ho2].
              unfold BoundedLevel, SQ.enqueue; simpl. lia.
           ++ unfold BoundedLevel, SQ.enqueue; simpl.
              pose proof max_int_pos. lia.
        -- rewrite PF.add_neq_o in Hf; [|exact Hneq]. exact (Hbb p' l' Hf).
      * exact (Hbb p' l' Hf).
    + intros p' l' Hf. destruct (direction msg) eqn:Hdir; simpl in *.
      * exact (Hba p' l' Hf).
      * destruct (Z.eq_dec (price (order_val msg)) p') as [Heq | Hneq].
        -- rewrite Heq in Hf. rewrite PF.add_eq_o in Hf; [|reflexivity]. injection Hf as <-.
           unfold tree_submit_level.
           unfold tree_msg_side_map in Hlvl. rewrite Hdir, Heq in Hlvl.
           destruct (PM.find p' (tb_asks tb)) as [old|] eqn:Hold.
           ++ simpl in Hlvl. destruct (Hba p' old Hold) as [Ho1 Ho2].
              unfold BoundedLevel, SQ.enqueue; simpl. lia.
           ++ unfold BoundedLevel, SQ.enqueue; simpl.
              pose proof max_int_pos. lia.
        -- rewrite PF.add_neq_o in Hf; [|exact Hneq]. exact (Hba p' l' Hf).
    + intros oid' o' Hf. destruct (direction msg); simpl in Hf;
      destruct (Z.eq_dec (id (order_val msg)) oid') as [Heq | Hneq];
      try (rewrite Heq in Hf; rewrite OF.add_eq_o in Hf; [injection Hf as <-; lia | reflexivity]);
      try (rewrite OF.add_neq_o in Hf; [exact (Hbo oid' o' Hf) | exact Hneq]).
  - apply bounded_reduce_liquidity; auto.
  - apply bounded_reduce_liquidity; auto.
  - apply bounded_reduce_liquidity; auto.
Qed.

Theorem tree_safe_step_bounded : forall tb msg,
  SafeTreeBook tb ->
  BoundedBook tb ->
  BoundedBook (fst (fst (tree_safe_process_message tb msg))).
Proof.
  intros tb msg [Hv Hus] Hbnd.
  unfold tree_safe_process_message, tree_guarded_step, tree_check_safe.
  destruct (tree_check_cheap tb msg && no_overflow_check tb msg) eqn:E.
  - cbn [fst].
    rewrite andb_true_iff in E. destruct E as [Echeap Eovf].
    assert (Hm : ValidMessage (abs_book tb) msg).
    { apply (tree_check_cheap_correct tb msg Hv Hus). exact Echeap. }
    assert (Hnovf : NoOverflow tb msg).
    { apply (no_overflow_check_correct tb msg Hbnd); [|exact Eovf].
      intro Hev. unfold tree_check_cheap in Echeap. rewrite Hev in Echeap.
      unfold tree_check_cheap_active in Echeap.
      rewrite andb_true_iff, Z.leb_le in Echeap. exact (proj1 Echeap). }
    apply bounded_step; assumption.
  - cbn [fst]. exact Hbnd.
Qed.

Theorem tree_safe_run_bounded : forall msgs tb,
  SafeTreeBook tb ->
  BoundedBook tb ->
  BoundedBook (tree_guarded_run tree_check_safe tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hsafe Hbnd.
  - exact Hbnd.
  - cbn [tree_guarded_run].
    apply IH.
    + exact (tree_safe_step_valid tb m Hsafe).
    + exact (tree_safe_step_bounded tb m Hsafe Hbnd).
Qed.

Corollary tree_safe_run_from_empty_bounded : forall msgs,
  BoundedBook (tree_guarded_run tree_check_safe tree_empty msgs).
Proof.
  intro msgs.
  apply tree_safe_run_bounded; [apply tree_empty_safe | apply empty_bounded].
Qed.

(* Subtree sum_sz bound: every subtree's sum_sz is bounded by the root's tree_size <= max_int. *)
Lemma subtree_sumsz_nonneg : forall tr,
  valid_sizes tr ->
  ForallTree (fun _ _ sz => 0 <= sz) tr ->
  0 <= SQ.tree_size tr.
Proof.
  induction tr as [|h k o s ss l IHl r IHr]; intros Hvs Hft; simpl; [lia|].
  destruct Hvs as [Heq [Hvl Hvr]].
  inversion Hft as [|? ? ? ? ? ? ? Hs Hl Hr]; subst.
  specialize (IHl Hvl Hl). specialize (IHr Hvr Hr). lia.
Qed.

Lemma tree_size_children_le : forall h k o s ss l r,
  valid_sizes (SQ.Node h k o s ss l r) ->
  ForallTree (fun _ _ sz => 0 <= sz) (SQ.Node h k o s ss l r) ->
  0 <= SQ.tree_size l <= ss /\ 0 <= SQ.tree_size r <= ss.
Proof.
  intros h k o s ss l r Hvs Hft.
  destruct Hvs as [Heq [Hvl Hvr]].
  inversion Hft as [|? ? ? ? ? ? ? Hs Hl Hr]; subst.
  pose proof (subtree_sumsz_nonneg l Hvl Hl) as Hsl.
  pose proof (subtree_sumsz_nonneg r Hvr Hr) as Hsr.
  lia.
Qed.
