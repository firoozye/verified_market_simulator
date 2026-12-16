From Coq Require Import ZArith List Lia Bool.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.MarketBook.
Require Import proofs.DeltaSoundness.
Require Import proofs.TreeRefinement.

Import ListNotations.
Open Scope Z_scope.

(* Step B: UniqueSide invariant and its preservation. *)

Module PM := MarketBook.PriceMap.
Module OM := MarketBook.OrderMap.
Module PF := MarketBook.PriceMapFacts.
Module OF := MarketBook.OrderMapFacts.

Definition queued_on (m : PM.t price_level) (oid : Z) : Prop :=
  exists p l, PM.find p m = Some l /\ In oid (map fst (rev l.(queue_rev))).

Definition UniqueSide (b : MarketBook.t) : Prop :=
  forall oid, ~ (queued_on b.(bids) oid /\ queued_on b.(asks) oid).

Lemma empty_unique_side : UniqueSide MarketBook.empty.
Proof.
  intros oid [[p [l [Hf _]]] _].
  unfold MarketBook.empty in Hf. cbn [bids] in Hf.
  rewrite PF.empty_o in Hf. discriminate.
Qed.

Lemma queued_on_empty : forall oid, ~ queued_on (PM.empty price_level) oid.
Proof.
  intros oid [p [l [Hf _]]]. rewrite PF.empty_o in Hf. discriminate.
Qed.

Lemma queued_on_add : forall m p l oid,
  queued_on (PM.add p l m) oid ->
  queued_on m oid \/ In oid (map fst (rev l.(queue_rev))).
Proof.
  intros m p l oid [p' [l' [Hf Hin]]].
  rewrite PF.add_o in Hf.
  destruct (PM.E.eq_dec p p').
  - subst. injection Hf as <-. right. exact Hin.
  - left. exists p', l'. split; [exact Hf | exact Hin].
Qed.

Lemma queued_on_remove : forall m p oid,
  queued_on (PM.remove p m) oid ->
  queued_on m oid.
Proof.
  intros m p oid [p' [l' [Hf Hin]]].
  rewrite PF.remove_o in Hf.
  destruct (PM.E.eq_dec p p'); [discriminate|].
  exists p', l'. split; [exact Hf | exact Hin].
Qed.

Lemma queued_on_in_orders : forall b s oid,
  ValidBook b ->
  queued_on (side_map b s) oid ->
  exists ord, OM.find oid b.(orders) = Some ord.
Proof.
  intros b s oid [Hb Ha] [p [l [Hf Hin]]].
  destruct s.
  - specialize (Hb p l Hf).
    destruct Hb as [Hvq [Hnd [Hvol Hpr]]].
    apply in_map_iff in Hin. destruct Hin as [[oid0 q_pos] [Heq Hin_rev]].
    cbn [fst] in Heq. subst oid0.
    destruct (Hpr oid q_pos Hin_rev) as [ord [Hfind _]].
    exists ord. exact Hfind.
  - specialize (Ha p l Hf).
    destruct Ha as [Hvq [Hnd [Hvol Hpr]]].
    apply in_map_iff in Hin. destruct Hin as [[oid0 q_pos] [Heq Hin_rev]].
    cbn [fst] in Heq. subst oid0.
    destruct (Hpr oid q_pos Hin_rev) as [ord [Hfind _]].
    exists ord. exact Hfind.
Qed.

Lemma list_update_side_queued_on : forall target_oid remove_qty is_full pr m oid,
  queued_on (fst (fst (list_update_side target_oid remove_qty is_full pr m))) oid ->
  queued_on m oid.
Proof.
  intros target_oid remove_qty is_full pr m oid Hq.
  unfold list_update_side in Hq.
  destruct (PM.find pr m) as [old_l|] eqn:Hf; [|exact Hq].
  destruct (MarketBook.apply_queue_reduction target_oid remove_qty old_l is_full) as [[new_l d] sp] eqn:Happ.
  destruct ((Z.gtb (total_volume new_l) 0 || negb (MarketBook.queue_is_empty (queue_rev new_l)))%bool).
  - cbn [fst] in Hq. destruct Hq as [p' [l' [Hf' Hin']]].
    rewrite PF.add_o in Hf'.
    destruct (PM.E.eq_dec pr p').
    + subst p'. injection Hf' as <-.
      unfold MarketBook.apply_queue_reduction, MarketBook.cancel_queue in Happ.
      pose proof (filter_and_shift_equiv (rev (queue_rev old_l)) target_oid remove_qty is_full [] 0 0) as Heq.
      rewrite Heq in Happ.
      destruct (filter_and_shift_spec target_oid remove_qty is_full (rev (queue_rev old_l)) 0 0) as [[new_q fd] fs] eqn:Hspec.
      injection Happ as Heq_l _ _.
      cbn [queue_rev] in Hin'. rewrite <- Heq_l in Hin'. cbn [queue_rev] in Hin'.
      rewrite app_nil_r, rev_involutive in Hin'.
      exists pr, old_l. split; [exact Hf|].
      apply (filter_and_shift_spec_in_subset (rev (queue_rev old_l)) target_oid remove_qty is_full 0 0 oid).
      rewrite Hspec. exact Hin'.
    + exists p', l'. split; [exact Hf' | exact Hin'].
  - cbn [fst] in Hq. destruct Hq as [p' [l' [Hf' Hin']]].
    rewrite PF.remove_o in Hf'.
    destruct (PM.E.eq_dec pr p'); [discriminate|].
    exists p', l'. split; [exact Hf' | exact Hin'].
Qed.

Lemma enqueue_ids_rev : forall oid pos sz q,
  map fst (rev (MarketBook.enqueue oid pos sz q)) = map fst (rev q) ++ [oid].
Proof.
  intros oid pos sz q. unfold MarketBook.enqueue.
  cbn [rev]. rewrite map_app. reflexivity.
Qed.

Lemma process_initial_order_unique_side : forall b msg,
  ValidBook b -> UniqueSide b -> ValidMessage b msg -> msg.(event_type_val) = Submit ->
  UniqueSide (process_initial_order b msg).
Proof.
  intros b msg Hvb Hus Hvm Htype.
  assert (Hact : ValidActiveMessage b msg).
  { apply valid_message_active; try exact Hvm; intro He; rewrite He in Htype; discriminate. }
  unfold ValidActiveMessage in Hact. rewrite Htype in Hact.
  destruct Hact as [Hsz Hfresh].
  unfold UniqueSide. intros oid [Hqb Hqa].
  unfold process_initial_order in Hqb, Hqa.
  destruct (match direction msg with Buy => true | Sell => false end) eqn:Hdir.
  - cbn [asks] in Hqa.
    cbn [bids] in Hqb.
    apply queued_on_add in Hqb.
    destruct Hqb as [Hqb_old | Hin_new].
    + apply (Hus oid). split; [exact Hqb_old | exact Hqa].
    + destruct (PM.find (price (order_val msg)) (bids b)) as [l|] eqn:Hfl;
        cbn [queue_rev] in Hin_new;
        rewrite enqueue_ids_rev in Hin_new;
        apply in_app_or in Hin_new;
        destruct Hin_new as [Hin_l | [Heq_oid | []]].
      * apply (Hus oid). split; [|exact Hqa].
        exists (price (order_val msg)), l. split; [exact Hfl | exact Hin_l].
      * subst oid.
        assert (Hqa_in: exists ord, OM.find (Models.id (order_val msg)) (orders b) = Some ord)
          by (apply (queued_on_in_orders b Sell _ Hvb); exact Hqa).
        destruct Hqa_in as [ord Hord]. rewrite Hord in Hfresh. discriminate.
      * cbn in Hin_l. destruct Hin_l.
      * subst oid.
        assert (Hqa_in: exists ord, OM.find (Models.id (order_val msg)) (orders b) = Some ord)
          by (apply (queued_on_in_orders b Sell _ Hvb); exact Hqa).
        destruct Hqa_in as [ord Hord]. rewrite Hord in Hfresh. discriminate.
  - cbn [bids] in Hqb.
    cbn [asks] in Hqa.
    apply queued_on_add in Hqa.
    destruct Hqa as [Hqa_old | Hin_new].
    + apply (Hus oid). split; [exact Hqb | exact Hqa_old].
    + destruct (PM.find (price (order_val msg)) (asks b)) as [l|] eqn:Hfl;
        cbn [queue_rev] in Hin_new;
        rewrite enqueue_ids_rev in Hin_new;
        apply in_app_or in Hin_new;
        destruct Hin_new as [Hin_l | [Heq_oid | []]].
      * apply (Hus oid). split; [exact Hqb|].
        exists (price (order_val msg)), l. split; [exact Hfl | exact Hin_l].
      * subst oid.
        assert (Hqb_in: exists ord, OM.find (Models.id (order_val msg)) (orders b) = Some ord)
          by (apply (queued_on_in_orders b Buy _ Hvb); exact Hqb).
        destruct Hqb_in as [ord Hord]. rewrite Hord in Hfresh. discriminate.
      * cbn in Hin_l. destruct Hin_l.
      * subst oid.
        assert (Hqb_in: exists ord, OM.find (Models.id (order_val msg)) (orders b) = Some ord)
          by (apply (queued_on_in_orders b Buy _ Hvb); exact Hqb).
        destruct Hqb_in as [ord Hord]. rewrite Hord in Hfresh. discriminate.
Qed.


Lemma reduce_liquidity_unique_side : forall b msg,
  ValidBook b -> UniqueSide b -> ValidMessage b msg ->
  event_type_val msg <> Submit ->
  event_type_val msg <> Unknown ->
  event_type_val msg <> CrossTrade ->
  event_type_val msg <> TradingHalt ->
  UniqueSide (fst (reduce_liquidity b msg)).
Proof.
  intros b msg Hvb Hus Hvm Hnot_sub Hnot_unk Hnot_ct Hnot_th.
  destruct (event_type_val msg) eqn:Hev; try congruence.
  - (* Cancel *)
    assert (Hact : ValidActiveMessage b msg) by (apply valid_message_active; auto; congruence).
    unfold ValidActiveMessage in Hact. rewrite Hev in Hact.
    destruct (MarketBook.get_target_order_details b msg) as [[[target_oid|] qty] full] eqn:Ht; [|destruct Hact as [_ []]].
    destruct Hact as [Hsz [ord [Hfo [Hord_sz Hside]]]].
    rewrite (reduce_liquidity_resolved b msg target_oid qty full ord); [|congruence | exact Ht | exact Hfo].
    unfold UniqueSide. intros oid [Hqb Hqa].
    destruct (direction msg) eqn:Hdir.
    + destruct (list_update_side target_oid qty full (Models.price ord) (bids b)) as [[new_bids delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [|exact Hqa].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (bids b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqb. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (bids b) oid Hq_fst).
    + destruct (list_update_side target_oid qty full (Models.price ord) (asks b)) as [[new_asks delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [exact Hqb|].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (asks b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqa. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (asks b) oid Hq_fst).
  - (* Delete *)
    assert (Hact : ValidActiveMessage b msg) by (apply valid_message_active; auto; congruence).
    unfold ValidActiveMessage in Hact. rewrite Hev in Hact.
    destruct (MarketBook.get_target_order_details b msg) as [[[target_oid|] qty] full] eqn:Ht; [|destruct Hact as [_ []]].
    destruct Hact as [Hsz [ord [Hfo [Hord_sz Hside]]]].
    rewrite (reduce_liquidity_resolved b msg target_oid qty full ord); [|congruence | exact Ht | exact Hfo].
    unfold UniqueSide. intros oid [Hqb Hqa].
    destruct (direction msg) eqn:Hdir.
    + destruct (list_update_side target_oid qty full (Models.price ord) (bids b)) as [[new_bids delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [|exact Hqa].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (bids b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqb. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (bids b) oid Hq_fst).
    + destruct (list_update_side target_oid qty full (Models.price ord) (asks b)) as [[new_asks delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [exact Hqb|].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (asks b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqa. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (asks b) oid Hq_fst).
  - (* ExecuteVisible *)
    assert (Hact : ValidActiveMessage b msg) by (apply valid_message_active; auto; congruence).
    unfold ValidActiveMessage in Hact. rewrite Hev in Hact.
    destruct (MarketBook.get_target_order_details b msg) as [[[target_oid|] qty] full] eqn:Ht; [|destruct Hact as [_ []]].
    destruct Hact as [Hsz [ord [Hfo [Hord_sz Hside]]]].
    rewrite (reduce_liquidity_resolved b msg target_oid qty full ord); [|congruence | exact Ht | exact Hfo].
    unfold UniqueSide. intros oid [Hqb Hqa].
    destruct (direction msg) eqn:Hdir.
    + destruct (list_update_side target_oid qty full (Models.price ord) (bids b)) as [[new_bids delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [|exact Hqa].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (bids b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqb. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (bids b) oid Hq_fst).
    + destruct (list_update_side target_oid qty full (Models.price ord) (asks b)) as [[new_asks delta] sp] eqn:Hup.
      cbn [bids asks fst] in Hqb, Hqa.
      apply (Hus oid). split; [exact Hqb|].
      assert (Hq_fst : queued_on (fst (fst (list_update_side target_oid qty full (Models.price ord) (asks b)))) oid).
      { rewrite Hup. cbn [fst]. exact Hqa. }
      apply (list_update_side_queued_on target_oid qty full (Models.price ord) (asks b) oid Hq_fst).
  - (* ExecuteHidden *)
    unfold MarketBook.reduce_liquidity. rewrite Hev.
    cbn [fst]. exact Hus.
Qed.

Theorem process_message_unique_side : forall b msg,
  ValidBook b -> UniqueSide b -> ValidMessage b msg ->
  UniqueSide (fst (process_message b msg)).
Proof.
  intros b msg Hvb Hus Hvm.
  unfold MarketBook.process_message.
  destruct (event_type_val msg) eqn:Hev.
  - cbn [fst]. exact Hus.
  - cbn [fst]. apply (process_initial_order_unique_side b msg Hvb Hus Hvm Hev).
  - apply (reduce_liquidity_unique_side b msg Hvb Hus Hvm); congruence.
  - apply (reduce_liquidity_unique_side b msg Hvb Hus Hvm); congruence.
  - apply (reduce_liquidity_unique_side b msg Hvb Hus Hvm); congruence.
  - apply (reduce_liquidity_unique_side b msg Hvb Hus Hvm); congruence.
  - cbn [fst]. exact Hus.
  - cbn [fst]. exact Hus.
Qed.

Lemma UniqueSide_equiv : forall b1 b2,
  book_equiv b1 b2 -> UniqueSide b2 -> UniqueSide b1.
Proof.
  intros b1 b2 [_ [Hb Ha]] Hus oid [[p [l [Hfb Hinb]]] [q [k [Hfa Hina]]]].
  apply (Hus oid). split.
  - exists p, l. split; [|exact Hinb].
    rewrite <- (Hb p). exact Hfb.
  - exists q, k. split; [|exact Hina].
    rewrite <- (Ha q). exact Hfa.
Qed.
