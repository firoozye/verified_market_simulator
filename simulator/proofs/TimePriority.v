From Coq Require Import ZArith List Lia Bool.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.MarketBook.
Require Import proofs.TreeBook.
Require Import proofs.TreeRefinement.

Import ListNotations.
Open Scope Z_scope.

Module PM := MarketBook.PriceMap.
Module OM := MarketBook.OrderMap.
Module PF := MarketBook.PriceMapFacts.

(* Time Priority / FIFO preservation inside a price level. *)

Definition ids (q : order_queue) : list Z := map fst (rev q).

Lemma enqueue_ids : forall oid pos sz q,
  ids (MarketBook.enqueue oid pos sz q) = ids q ++ [oid].
Proof.
  intros oid pos sz q.
  unfold ids, MarketBook.enqueue.
  cbn [rev].
  rewrite map_app.
  cbn [map].
  reflexivity.
Qed.

Lemma filter_and_shift_spec_ids : forall q oid remove_qty is_full delta start_pos,
  map fst (let '(new_q, _, _) := filter_and_shift_spec oid remove_qty is_full q delta start_pos in new_q) =
  if is_full then filter (fun o => negb (Z.eqb o oid)) (map fst q) else map fst q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros oid remove_qty is_full delta start_pos.
  - simpl. destruct is_full; reflexivity.
  - destruct is_full.
    + cbn [filter_and_shift_spec map filter].
      destruct (Z.eqb q_oid oid) eqn:Heq.
      * destruct (filter_and_shift_spec oid remove_qty true rest (- remove_qty) q_pos) as [[new_rest fd] fs] eqn:Hspec.
        cbn [fst]. rewrite Heq. cbn [negb].
        specialize (IH oid remove_qty true (- remove_qty) q_pos).
        rewrite Hspec in IH.
        exact IH.
      * destruct (filter_and_shift_spec oid remove_qty true rest delta start_pos) as [[new_rest fd] fs] eqn:Hspec.
        cbn [fst]. rewrite Heq. cbn [negb map].
        f_equal.
        specialize (IH oid remove_qty true delta start_pos).
        rewrite Hspec in IH.
        exact IH.
    + cbn [filter_and_shift_spec map].
      destruct (Z.eqb q_oid oid) eqn:Heq.
      * destruct (filter_and_shift_spec oid remove_qty false rest (- remove_qty) q_pos) as [[new_rest fd] fs] eqn:Hspec.
        cbn [map].
        f_equal.
        specialize (IH oid remove_qty false (- remove_qty) q_pos).
        rewrite Hspec in IH.
        exact IH.
      * destruct (filter_and_shift_spec oid remove_qty false rest delta start_pos) as [[new_rest fd] fs] eqn:Hspec.
        cbn [map].
        f_equal.
        specialize (IH oid remove_qty false delta start_pos).
        rewrite Hspec in IH.
        exact IH.
Qed.

Lemma cancel_queue_ids : forall oid qty full q q' d s,
  MarketBook.cancel_queue oid qty full q = (q', d, s) ->
  ids q' = if full then filter (fun o => negb (Z.eqb o oid)) (ids q) else ids q.
Proof.
  intros oid qty full q q' d s Hcancel.
  unfold MarketBook.cancel_queue in Hcancel.
  pose proof (filter_and_shift_equiv (rev q) oid qty full [] 0 0) as Hequiv.
  rewrite Hequiv in Hcancel.
  destruct (filter_and_shift_spec oid qty full (rev q) 0 0) as [[spec_q fd] fs] eqn:Hspec.
  rewrite app_nil_r in Hcancel.
  injection Hcancel as Hq' Hd Hs.
  subst q' d s.
  unfold ids.
  rewrite rev_involutive.
  pose proof (filter_and_shift_spec_ids (rev q) oid qty full 0 0) as Hids.
  rewrite Hspec in Hids.
  exact Hids.
Qed.

Definition level_ids (b : MarketBook.t) (s : side) (p : Z) : list Z :=
  let m := match s with Buy => b.(bids) | Sell => b.(asks) end in
  match PM.find p m with
  | Some l => ids l.(queue_rev)
  | None => []
  end.

Lemma filter_negb_existsb_empty : forall L,
  filter (fun o => negb (existsb (Z.eqb o) [])) L = L.
Proof.
  induction L as [|x xs IH].
  - reflexivity.
  - change (filter (fun o => negb (existsb (Z.eqb o) [])) (x :: xs)) with
      (x :: filter (fun o => negb (existsb (Z.eqb o) [])) xs).
    f_equal.
    exact IH.
Qed.

Lemma existsb_single : forall x o,
  existsb (Z.eqb o) [x] = (o =? x).
Proof.
  intros x o. cbn [existsb orb]. rewrite orb_false_r. reflexivity.
Qed.

Lemma filter_negb_existsb_single : forall x L,
  filter (fun o => negb (existsb (Z.eqb o) [x])) L =
  filter (fun o => negb (Z.eqb o x)) L.
Proof.
  intros x L.
  induction L as [|y ys IH].
  - reflexivity.
  - cbn [filter].
    rewrite existsb_single.
    destruct (negb (y =? x)).
    + f_equal. exact IH.
    + exact IH.
Qed.

Lemma in_filter_negb_existsb : forall x L removed,
  In x (filter (fun o => negb (existsb (Z.eqb o) removed)) L) ->
  In x L.
Proof.
  intros x L removed Hin.
  apply filter_In in Hin.
  destruct Hin; assumption.
Qed.

Lemma level_ids_same : forall b b' s p,
  (match s with Buy => b'.(bids) | Sell => b'.(asks) end) =
  (match s with Buy => b.(bids) | Sell => b.(asks) end) ->
  level_ids b' s p = level_ids b s p.
Proof.
  intros b b' s p H.
  unfold level_ids.
  rewrite H.
  reflexivity.
Qed.

Lemma process_initial_order_time_priority : forall b msg s p,
  ValidBook b -> ValidMessage b msg -> event_type_val msg = Submit ->
  let b' := process_initial_order b msg in
  exists removed added,
    level_ids b' s p = filter (fun o => negb (existsb (Z.eqb o) removed)) (level_ids b s p) ++ added
    /\ (forall o, In o added -> ~ In o (level_ids b s p))
    /\ (length removed <= 1)%nat
    /\ (length added <= 1)%nat
    /\ (forall o, In o removed -> exists qty full, MarketBook.get_target_order_details b msg = (Some o, qty, full))
    /\ (forall o, In o added -> o = id (order_val msg)).
Proof.
  intros b msg s p Hvb Hvm Hsub.
  unfold process_initial_order.
  destruct (direction msg) eqn:Hdir; cbn [direction].
  - (* direction = Buy *)
    destruct s.
    + (* side = Buy *)
      cbn [bids].
      destruct (Z.eqb p (price (order_val msg))) eqn:Heq_p.
      * apply Z.eqb_eq in Heq_p; subst p.
        unfold level_ids. cbn [bids].
        rewrite PF.add_eq_o by reflexivity.
        destruct (PM.find (price (order_val msg)) (bids b)) as [l|] eqn:Hfind_l.
        -- exists [], [id (order_val msg)].
           split; [|split; [|split; [|split; [|split]]]].
           ++ rewrite filter_negb_existsb_empty.
              cbn [queue_rev].
              rewrite enqueue_ids.
              reflexivity.
           ++ intros o Hin_add. simpl in Hin_add. destruct Hin_add as [Heq_o|[]]; subst o.
              unfold ValidMessage in Hvm. rewrite Hsub in Hvm. unfold ValidActiveMessage in Hvm. rewrite Hsub in Hvm.
              destruct Hvm as [_ Hnotin_orders].
              destruct Hvb as [Hbids _].
              pose proof (Hbids (price (order_val msg)) l Hfind_l) as Hvl.
              destruct Hvl as [Hq _].
              intro Hin_q.
              pose proof (in_queue_in_orders _ _ _ _ Hq Hin_q) as [ord Hfind_ord].
              rewrite Hnotin_orders in Hfind_ord. discriminate.
           ++ simpl; lia.
           ++ simpl; lia.
           ++ intros o [].
           ++ intros o [Heq_o|[]]; subst o; reflexivity.
        -- exists [], [id (order_val msg)].
           split; [|split; [|split; [|split; [|split]]]].
           ++ unfold ids, enqueue, empty_queue. cbn [rev map filter app]. reflexivity.
           ++ intros o Hin_add. simpl in Hin_add. destruct Hin_add as [Heq_o|[]]; subst o.
              intro Hf. inversion Hf.
           ++ simpl; lia.
           ++ simpl; lia.
           ++ intros o [].
           ++ intros o [Heq_o|[]]; subst o; reflexivity.
      * apply Z.eqb_neq in Heq_p.
        unfold level_ids. cbn [bids].
        rewrite PF.add_neq_o by auto.
        exists [], [].
        split; [|split; [|split; [|split; [|split]]]].
        -- rewrite filter_negb_existsb_empty, app_nil_r. reflexivity.
        -- intros o [].
        -- simpl; lia.
        -- simpl; lia.
        -- intros o [].
        -- intros o [].
    + (* side = Sell *)
      cbn [asks].
      exists [], [].
      split; [|split; [|split; [|split; [|split]]]].
      * rewrite filter_negb_existsb_empty, app_nil_r. reflexivity.
      * intros o [].
      * simpl; lia.
      * simpl; lia.
      * intros o [].
      * intros o [].
  - (* direction = Sell *)
    destruct s.
    + (* side = Buy *)
      cbn [bids].
      exists [], [].
      split; [|split; [|split; [|split; [|split]]]].
      * rewrite filter_negb_existsb_empty, app_nil_r. reflexivity.
      * intros o [].
      * simpl; lia.
      * simpl; lia.
      * intros o [].
      * intros o [].
    + (* side = Sell *)
      cbn [asks].
      destruct (Z.eqb p (price (order_val msg))) eqn:Heq_p.
      * apply Z.eqb_eq in Heq_p; subst p.
        unfold level_ids. cbn [asks].
        rewrite PF.add_eq_o by reflexivity.
        destruct (PM.find (price (order_val msg)) (asks b)) as [l|] eqn:Hfind_l.
        -- exists [], [id (order_val msg)].
           split; [|split; [|split; [|split; [|split]]]].
           ++ rewrite filter_negb_existsb_empty.
              cbn [queue_rev].
              rewrite enqueue_ids.
              reflexivity.
           ++ intros o Hin_add. simpl in Hin_add. destruct Hin_add as [Heq_o|[]]; subst o.
              unfold ValidMessage in Hvm. rewrite Hsub in Hvm. unfold ValidActiveMessage in Hvm. rewrite Hsub in Hvm.
              destruct Hvm as [_ Hnotin_orders].
              destruct Hvb as [_ Hasks].
              pose proof (Hasks (price (order_val msg)) l Hfind_l) as Hvl.
              destruct Hvl as [Hq _].
              intro Hin_q.
              pose proof (in_queue_in_orders _ _ _ _ Hq Hin_q) as [ord Hfind_ord].
              rewrite Hnotin_orders in Hfind_ord. discriminate.
           ++ simpl; lia.
           ++ simpl; lia.
           ++ intros o [].
           ++ intros o [Heq_o|[]]; subst o; reflexivity.
        -- exists [], [id (order_val msg)].
           split; [|split; [|split; [|split; [|split]]]].
           ++ unfold ids, enqueue, empty_queue. cbn [rev map filter app]. reflexivity.
           ++ intros o Hin_add. simpl in Hin_add. destruct Hin_add as [Heq_o|[]]; subst o.
              intro Hf. inversion Hf.
           ++ simpl; lia.
           ++ simpl; lia.
           ++ intros o [].
           ++ intros o [Heq_o|[]]; subst o; reflexivity.
      * apply Z.eqb_neq in Heq_p.
        unfold level_ids. cbn [asks].
        rewrite PF.add_neq_o by auto.
        exists [], [].
        split; [|split; [|split; [|split; [|split]]]].
        -- rewrite filter_negb_existsb_empty, app_nil_r. reflexivity.
        -- intros o [].
        -- simpl; lia.
        -- simpl; lia.
        -- intros o [].
        -- intros o [].
Qed.



Lemma existsb_Z_eqb_In : forall x L,
  In x L -> existsb (Z.eqb x) L = true.
Proof.
  intros x L Hin.
  induction L as [|y ys IH].
  - destruct Hin.
  - destruct Hin as [Heq|Hin].
    + subst y. cbn [existsb]. rewrite Z.eqb_refl. reflexivity.
    + cbn [existsb]. rewrite IH; [apply orb_true_r | exact Hin].
Qed.

Lemma filter_negb_existsb_In : forall L1 L2,
  (forall x, In x L1 -> In x L2) ->
  filter (fun o => negb (existsb (Z.eqb o) L2)) L1 = [].
Proof.
  induction L1 as [|x xs IH]; intros L2 Hsub.
  - reflexivity.
  - cbn [filter].
    assert (Hin : In x L2) by (apply Hsub; left; reflexivity).
    pose proof (existsb_Z_eqb_In x L2 Hin) as Hx.
    rewrite Hx. cbn [negb].
    apply IH.
    intros y Hy. apply Hsub. right; exact Hy.
Qed.

Corollary filter_negb_existsb_self : forall L,
  filter (fun o => negb (existsb (Z.eqb o) L)) L = [].
Proof.
  intro L. apply filter_negb_existsb_In. intros x Hin; exact Hin.
Qed.

Definition map_level_ids (m : PM.t price_level) (p : Z) : list Z :=
  match PM.find p m with
  | Some l => ids l.(queue_rev)
  | None => []
  end.

Lemma level_ids_bids : forall b p,
  level_ids b Buy p = map_level_ids (bids b) p.
Proof. reflexivity. Qed.

Lemma level_ids_asks : forall b p,
  level_ids b Sell p = map_level_ids (asks b) p.
Proof. reflexivity. Qed.

Lemma list_update_side_ids : forall oid qty full level_price m p,
  let m' := fst (fst (list_update_side oid qty full level_price m)) in
  exists removed,
    map_level_ids m' p = filter (fun o => negb (existsb (Z.eqb o) removed)) (map_level_ids m p)
    /\ (forall o, In o removed -> o = oid)
    /\ (length removed <= 1)%nat.
Proof.
  intros oid qty full level_price m p.
  unfold list_update_side.
  destruct (PM.find level_price m) as [old_level|] eqn:Hfind.
  - destruct (apply_queue_reduction oid qty old_level full) as [[new_level delta] sp] eqn:Happ.
    cbn [fst].
    destruct (Z.eqb p level_price) eqn:Heq_p.
    + apply Z.eqb_eq in Heq_p; subst p.
      destruct ((total_volume new_level >? 0) || negb (queue_is_empty (queue_rev new_level))) eqn:Hkeep.
      * unfold map_level_ids. rewrite PF.add_eq_o by reflexivity.
        unfold apply_queue_reduction in Happ.
        destruct (cancel_queue oid qty full (queue_rev old_level)) as [[q' d] s] eqn:Hcq.
        injection Happ as Heq_nl _ _. subst new_level.
        cbn [queue_rev].
        pose proof (cancel_queue_ids oid qty full (queue_rev old_level) q' d s Hcq) as Hids.
        destruct full.
        -- exists [oid]. split; [|split].
           ++ rewrite filter_negb_existsb_single. unfold map_level_ids. rewrite Hfind. exact Hids.
           ++ intros o [Heq|[]]; subst o; reflexivity.
           ++ simpl; lia.
        -- exists []. split; [|split].
           ++ rewrite filter_negb_existsb_empty. unfold map_level_ids. rewrite Hfind. exact Hids.
           ++ intros o [].
           ++ simpl; lia.
      * unfold map_level_ids. rewrite PF.remove_eq_o by reflexivity.
        unfold apply_queue_reduction in Happ.
        destruct (cancel_queue oid qty full (queue_rev old_level)) as [[q' d] s] eqn:Hcq.
        injection Happ as Heq_nl _ _. subst new_level.
        cbn [queue_rev] in Hkeep.
        apply orb_false_iff in Hkeep. destruct Hkeep as [_ Hempty].
        apply Bool.negb_false_iff in Hempty.
        unfold queue_is_empty in Hempty. destruct q' eqn:Hq'_nil; [|discriminate].
        pose proof (cancel_queue_ids oid qty full (queue_rev old_level) [] d s Hcq) as Hids.
        destruct full.
        -- exists [oid]. split; [|split].
           ++ rewrite filter_negb_existsb_single. unfold map_level_ids. rewrite Hfind.
              unfold ids in Hids. cbn [rev map] in Hids. exact Hids.
           ++ intros o [Heq|[]]; subst o; reflexivity.
           ++ simpl; lia.
        -- exists []. split; [|split].
           ++ rewrite filter_negb_existsb_empty. unfold map_level_ids. rewrite Hfind.
              unfold ids in Hids. cbn [rev map] in Hids. exact Hids.
           ++ intros o [].
           ++ simpl; lia.
    + apply Z.eqb_neq in Heq_p.
      destruct ((total_volume new_level >? 0) || negb (queue_is_empty (queue_rev new_level))) eqn:Hkeep.
      * unfold map_level_ids. rewrite PF.add_neq_o by auto.
        exists []. split; [|split].
        -- rewrite filter_negb_existsb_empty. reflexivity.
        -- intros o [].
        -- simpl; lia.
      * unfold map_level_ids. rewrite PF.remove_neq_o by auto.
        exists []. split; [|split].
        -- rewrite filter_negb_existsb_empty. reflexivity.
        -- intros o [].
        -- simpl; lia.
  - cbn [fst]. exists []. split; [|split].
    + rewrite filter_negb_existsb_empty. reflexivity.
    + intros o [].
    + simpl; lia.
Qed.

Lemma reduce_liquidity_time_priority : forall b msg s p,
  ValidBook b -> ValidMessage b msg ->
  In (event_type_val msg) [Cancel; Delete; ExecuteVisible; ExecuteHidden] ->
  let b' := fst (reduce_liquidity b msg) in
  exists removed added,
    level_ids b' s p = filter (fun o => negb (existsb (Z.eqb o) removed)) (level_ids b s p) ++ added
    /\ (forall o, In o added -> ~ In o (level_ids b s p))
    /\ (length removed <= 1)%nat
    /\ (length added <= 1)%nat
    /\ (forall o, In o removed -> exists qty full, MarketBook.get_target_order_details b msg = (Some o, qty, full))
    /\ (forall o, In o added -> o = id (order_val msg)).
Proof.
  intros b msg s p Hvb Hvm Hev_in.
  destruct Hev_in as [Hev | [Hev | [Hev | [Hev | []]]]]; symmetry in Hev.
  - (* Cancel *)
    assert (Hvm_act : ValidActiveMessage b msg).
    { unfold ValidMessage in Hvm. rewrite Hev in Hvm. exact Hvm. }
    pose proof (valid_message_target b msg Hvm_act
      ltac:(rewrite Hev; discriminate) ltac:(rewrite Hev; discriminate))
      as (oid & qty & full & ord & lvl & Hdet & Hfind_ord & Hfind_lvl & Hin).
    pose proof (reduce_liquidity_resolved b msg oid qty full ord
      ltac:(rewrite Hev; discriminate) Hdet Hfind_ord) as Hres.
    rewrite Hres. cbn [fst].
    destruct (direction msg) eqn:Hdir; destruct s;
      try (rewrite level_ids_bids, level_ids_bids; cbn [bids]);
      try (rewrite level_ids_asks, level_ids_asks; cbn [asks]);
      match goal with
      | |- context[list_update_side _ _ _ _ ?m] =>
          destruct (list_update_side oid qty full (price ord) m) as [[m' d] sp] eqn:Hup;
          cbn [fst]
      end;
      [ pose proof (list_update_side_ids oid qty full (price ord) (bids b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | pose proof (list_update_side_ids oid qty full (price ord) (asks b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []] ].
  - (* Delete *)
    assert (Hvm_act : ValidActiveMessage b msg).
    { unfold ValidMessage in Hvm. rewrite Hev in Hvm. exact Hvm. }
    pose proof (valid_message_target b msg Hvm_act
      ltac:(rewrite Hev; discriminate) ltac:(rewrite Hev; discriminate))
      as (oid & qty & full & ord & lvl & Hdet & Hfind_ord & Hfind_lvl & Hin).
    pose proof (reduce_liquidity_resolved b msg oid qty full ord
      ltac:(rewrite Hev; discriminate) Hdet Hfind_ord) as Hres.
    rewrite Hres. cbn [fst].
    destruct (direction msg) eqn:Hdir; destruct s;
      try (rewrite level_ids_bids, level_ids_bids; cbn [bids]);
      try (rewrite level_ids_asks, level_ids_asks; cbn [asks]);
      match goal with
      | |- context[list_update_side _ _ _ _ ?m] =>
          destruct (list_update_side oid qty full (price ord) m) as [[m' d] sp] eqn:Hup;
          cbn [fst]
      end;
      [ pose proof (list_update_side_ids oid qty full (price ord) (bids b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | pose proof (list_update_side_ids oid qty full (price ord) (asks b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []] ].
  - (* ExecuteVisible *)
    assert (Hvm_act : ValidActiveMessage b msg).
    { unfold ValidMessage in Hvm. rewrite Hev in Hvm. exact Hvm. }
    pose proof (valid_message_target b msg Hvm_act
      ltac:(rewrite Hev; discriminate) ltac:(rewrite Hev; discriminate))
      as (oid & qty & full & ord & lvl & Hdet & Hfind_ord & Hfind_lvl & Hin).
    pose proof (reduce_liquidity_resolved b msg oid qty full ord
      ltac:(rewrite Hev; discriminate) Hdet Hfind_ord) as Hres.
    rewrite Hres. cbn [fst].
    destruct (direction msg) eqn:Hdir; destruct s;
      try (rewrite level_ids_bids, level_ids_bids; cbn [bids]);
      try (rewrite level_ids_asks, level_ids_asks; cbn [asks]);
      match goal with
      | |- context[list_update_side _ _ _ _ ?m] =>
          destruct (list_update_side oid qty full (price ord) m) as [[m' d] sp] eqn:Hup;
          cbn [fst]
      end;
      [ pose proof (list_update_side_ids oid qty full (price ord) (bids b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | exists [], []; repeat split;
        [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []]
      | pose proof (list_update_side_ids oid qty full (price ord) (asks b) p) as [removed [Hrem [Htarget Hlen]]];
        rewrite Hup in Hrem; cbn [fst] in Hrem; exists removed, [];
        repeat split; [rewrite app_nil_r; exact Hrem | intros o [] | exact Hlen | simpl; lia |
                       intros o Hin_rem; specialize (Htarget o Hin_rem); subst o; exists qty, full; exact Hdet |
                       intros o []] ].
  - (* ExecuteHidden *)
    unfold reduce_liquidity. rewrite Hev. cbn [fst].
    exists [], [].
    repeat split;
      [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []].
Qed.

Theorem process_message_time_priority : forall b msg s p,
  ValidBook b -> ValidMessage b msg ->
  let b' := fst (process_message b msg) in
  exists removed added,
    level_ids b' s p = filter (fun o => negb (existsb (Z.eqb o) removed)) (level_ids b s p) ++ added
    /\ (forall o, In o added -> ~ In o (level_ids b s p))
    /\ (length removed <= 1)%nat
    /\ (length added <= 1)%nat
    /\ (forall o, In o removed -> exists qty full, MarketBook.get_target_order_details b msg = (Some o, qty, full))
    /\ (forall o, In o added -> o = id (order_val msg)).
Proof.
  intros b msg s p Hvb Hvm.
  unfold process_message.
  destruct (event_type_val msg) eqn:Hev.
  - (* Unknown *)
    cbn [fst]. exists [], [].
    repeat split;
      [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []].
  - (* Submit *)
    apply process_initial_order_time_priority; assumption.
  - (* Cancel *)
    apply reduce_liquidity_time_priority; auto.
    rewrite Hev. simpl. auto.
  - (* Delete *)
    apply reduce_liquidity_time_priority; auto.
    rewrite Hev. simpl. auto.
  - (* ExecuteVisible *)
    apply reduce_liquidity_time_priority; auto.
    rewrite Hev. simpl. auto.
  - (* ExecuteHidden *)
    apply reduce_liquidity_time_priority; auto.
    rewrite Hev. simpl. auto.
  - (* CrossTrade *)
    cbn [fst]. exists [], [].
    repeat split;
      [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []].
  - (* TradingHalt *)
    cbn [fst]. exists [], [].
    repeat split;
      [rewrite filter_negb_existsb_empty, app_nil_r; reflexivity | intros o [] | simpl; lia | simpl; lia | intros o [] | intros o []].
Qed.


Lemma book_equiv_level_ids : forall b1 b2 s p,
  book_equiv b1 b2 ->
  level_ids b1 s p = level_ids b2 s p.
Proof.
  intros b1 b2 s p [_ [Hb Ha]].
  unfold level_ids.
  destruct s.
  - rewrite (Hb p). reflexivity.
  - rewrite (Ha p). reflexivity.
Qed.

Theorem tree_process_message_time_priority : forall tb msg s p,
  ValidTreeBook tb -> ValidMessage (abs_book tb) msg ->
  let tb' := fst (tree_process_message tb msg) in
  exists removed added,
    level_ids (abs_book tb') s p = filter (fun o => negb (existsb (Z.eqb o) removed)) (level_ids (abs_book tb) s p) ++ added
    /\ (forall o, In o added -> ~ In o (level_ids (abs_book tb) s p))
    /\ (length removed <= 1)%nat
    /\ (length added <= 1)%nat
    /\ (forall o, In o removed -> exists qty full, MarketBook.get_target_order_details (abs_book tb) msg = (Some o, qty, full))
    /\ (forall o, In o added -> o = id (order_val msg)).
Proof.
  intros tb msg s p Hvtb Hvm.
  pose proof (tree_process_message_refines tb msg Hvtb Hvm) as Href.
  destruct Href as [Hequiv _].
  destruct Hvtb as [Hvb _].
  pose proof (process_message_time_priority (abs_book tb) msg s p Hvb Hvm) as Htop.
  destruct Htop as (removed & added & Hids & Hfresh & Hlen_r & Hlen_a & Htarget & Hadd).
  exists removed, added.
  repeat split; auto.
  rewrite (book_equiv_level_ids (abs_book (fst (tree_process_message tb msg)))
                                (fst (process_message (abs_book tb) msg)) s p Hequiv).
  exact Hids.
Qed.
