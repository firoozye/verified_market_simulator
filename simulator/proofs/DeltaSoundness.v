From Coq Require Import ZArith List Lia.
Require Import proofs.Models proofs.MarketBook.
Import ListNotations.
Open Scope Z_scope.

(* Queue-position delta soundness for liquidity reductions.
   For a valid message whose target resolves to (Some oid, qty, full), the delta
   returned by reduce_liquidity removes exactly qty, reports the target's own
   queue position, and carries the target's price and the message side.
   The theorem is stated over the resolved target because the message id need not
   be the id that is reduced; see DeltaSoundCounterexample.v. *)

(* Queue-position delta soundness for liquidity reductions.
   For a valid reduction whose target resolves to (Some oid, qty, full), the returned
   delta carries -qty, the target's own queue position, its price and its side. *)

(* Target absent: delta and start position pass through unchanged. *)
Lemma filter_and_shift_absent : forall q oid r full acc d sp,
  ~ In oid (map fst q) ->
  exists nq, filter_and_shift oid r full q acc d sp = (nq, d, sp).
Proof.
  induction q as [| [qo qp] rest IH]; intros oid r full acc d sp Hnin; simpl.
  - eauto.
  - destruct (Z.eqb qo oid) eqn:E.
    + apply Z.eqb_eq in E. exfalso. apply Hnin. simpl. left. exact E.
    + apply IH. intro Hin. apply Hnin. simpl. right. exact Hin.
Qed.

(* Target present once: delta is -r and start position is the target's own. *)
Lemma filter_and_shift_found : forall q oid r full acc d sp p,
  NoDup_OIDs q ->
  In (oid, p) q ->
  exists nq, filter_and_shift oid r full q acc d sp = (nq, (- r)%Z, p).
Proof.
  induction q as [| [qo qp] rest IH]; intros oid r full acc d sp p Hnd Hin; simpl.
  - contradiction.
  - destruct Hnd as [Hnotin Hnd].
    destruct (Z.eqb qo oid) eqn:E.
    + apply Z.eqb_eq in E. subst qo.
      destruct Hin as [Heq | Hin].
      * inversion Heq; subst. apply filter_and_shift_absent. exact Hnotin.
      * exfalso. apply Hnotin. apply in_map_iff. exists (oid, p). split; [reflexivity | exact Hin].
    + destruct Hin as [Heq | Hin].
      * inversion Heq; subst. rewrite Z.eqb_refl in E. discriminate.
      * apply IH; assumption.
Qed.

Definition side_map (b : t) (s : side) : PriceMap.t price_level :=
  match s with Sell => asks b | Buy => bids b end.

Theorem reduce_liquidity_delta_sound : forall b msg oid qty full,
  ValidBook b -> ValidActiveMessage b msg ->
  event_type_val msg <> Submit ->
  event_type_val msg <> ExecuteHidden ->
  get_target_order_details b msg = (Some oid, qty, full) ->
  let delta := snd (reduce_liquidity b msg) in
  exists ord lvl,
    OrderMap.find oid (orders b) = Some ord /\
    PriceMap.find (price ord) (side_map b (direction msg)) = Some lvl /\
    In (oid, start_queue_position delta) (rev (queue_rev lvl)) /\
    delta_val delta = (- qty)%Z /\
    delta_price delta = price ord /\
    delta_side delta = direction msg.
Proof.
  intros b msg oid qty full [Hbids Hasks] [_ Hm] HnS HnH Ht.
  assert (Hfacts : exists ord, OrderMap.find oid (orders b) = Some ord /\
            exists lvl, PriceMap.find (price ord) (side_map b (direction msg)) = Some lvl /\
                        In oid (map fst (rev (queue_rev lvl)))).
  { destruct (event_type_val msg); try congruence; rewrite Ht in Hm;
      destruct Hm as [ord [Hfo [_ Hside]]]; exists ord; (split; [exact Hfo|]);
      destruct (direction msg); destruct Hside as [lvl [Hfl [Hin _]]]; exists lvl; split; assumption. }
  destruct Hfacts as [ord [Hfo [lvl [Hfl Hin]]]].
  apply in_map_iff in Hin. destruct Hin as [[oid' p] [Hfst Hin]]. simpl in Hfst. subst oid'.
  assert (Hnd : NoDup_OIDs (rev (queue_rev lvl))).
  { destruct (direction msg); simpl in Hfl.
    - destruct (Hbids _ _ Hfl) as [_ [H _]]. exact H.
    - destruct (Hasks _ _ Hfl) as [_ [H _]]. exact H. }
  destruct (filter_and_shift_found (rev (queue_rev lvl)) oid qty full nil 0 0 p Hnd Hin) as [nq Hfs].
  exists ord, lvl.
  split; [exact Hfo|]. split; [exact Hfl|].
  unfold reduce_liquidity.
  destruct (event_type_val msg); try congruence;
    rewrite Ht; cbv beta iota zeta; rewrite Hfo; cbv beta iota zeta;
    destruct (direction msg); simpl in Hfl; rewrite Hfl;
    unfold apply_queue_reduction, cancel_queue; rewrite Hfs; simpl;
    repeat split; try reflexivity; exact Hin.
Qed.

Lemma reduce_liquidity_hidden_delta_zero : forall b msg,
  event_type_val msg = ExecuteHidden ->
  delta_val (snd (reduce_liquidity b msg)) = 0.
Proof.
  intros b msg H. unfold reduce_liquidity. rewrite H. reflexivity.
Qed.

(* Lifted to the top-level transition for the visible reduction events. *)
Corollary process_message_reduction_delta_sound : forall b msg oid qty full,
  ValidBook b -> ValidMessage b msg ->
  (event_type_val msg = Cancel \/ event_type_val msg = Delete \/ event_type_val msg = ExecuteVisible) ->
  get_target_order_details b msg = (Some oid, qty, full) ->
  let delta := snd (process_message b msg) in
  exists ord lvl,
    OrderMap.find oid (orders b) = Some ord /\
    PriceMap.find (price ord) (side_map b (direction msg)) = Some lvl /\
    In (oid, start_queue_position delta) (rev (queue_rev lvl)) /\
    delta_val delta = (- qty)%Z /\
    delta_price delta = price ord /\
    delta_side delta = direction msg.
Proof.
  intros b msg oid qty full Hb Hm He Ht.
  assert (Hpm : process_message b msg = reduce_liquidity b msg).
  { unfold process_message. destruct He as [He | [He | He]]; rewrite He; reflexivity. }
  rewrite Hpm.
  apply reduce_liquidity_delta_sound with (full := full); auto;
    try (apply valid_message_active; [exact Hm | ..]);
    destruct He as [He | [He | He]]; rewrite He; discriminate.
Qed.
