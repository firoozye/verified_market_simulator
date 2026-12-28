From Coq Require Import ZArith Bool List Lia.
Require Import proofs.MachineInt.
Require Import proofs.CausalScheduler.

Import ListNotations.
Open Scope Z_scope.

(* ========================================================================= *)
(* 1. Order relations, sortedness, and deterministic merge                   *)
(* ========================================================================= *)

Definition sched_le {A : Type} (x y : scheduled A) : Prop :=
  x.(sched_deliver_ns) < y.(sched_deliver_ns) \/
  (x.(sched_deliver_ns) = y.(sched_deliver_ns) /\ x.(sched_local_seq) <= y.(sched_local_seq)).

Inductive SchedSorted {A : Type} : list (scheduled A) -> Prop :=
  | SchedSorted_nil : SchedSorted []
  | SchedSorted_one : forall x, SchedSorted [x]
  | SchedSorted_cons : forall x y xs,
      sched_le x y ->
      SchedSorted (y :: xs) ->
      SchedSorted (x :: y :: xs).

Lemma sched_ltb_true : forall {A : Type} (x y : scheduled A),
  sched_ltb x y = true -> sched_le x y.
Proof.
  intros A x y H.
  unfold sched_ltb in H.
  apply orb_prop in H as [Hlt | Heq].
  - rewrite Z.ltb_lt in Hlt. left. exact Hlt.
  - apply andb_prop in Heq as [Hdeq Hseq].
    rewrite Z.eqb_eq in Hdeq. rewrite Z.ltb_lt in Hseq.
    right. split; [exact Hdeq | lia].
Qed.

Lemma sched_ltb_false : forall {A : Type} (x y : scheduled A),
  sched_ltb x y = false -> sched_le y x.
Proof.
  intros A x y H.
  unfold sched_ltb in H.
  apply orb_false_elim in H as [Hlt Heq].
  rewrite Z.ltb_ge in Hlt.
  destruct (Z.eq_dec y.(sched_deliver_ns) x.(sched_deliver_ns)) as [Hdeq | Hdneq].
  - rewrite <- Hdeq, Z.eqb_refl in Heq. cbn [andb] in Heq.
    rewrite Z.ltb_ge in Heq.
    right. split; assumption.
  - left. lia.
Qed.

Lemma insert_sorted_head_le : forall {A : Type} (z item x : scheduled A) (xs : list (scheduled A)),
  sched_le z item ->
  sched_le z x ->
  match insert_sorted item (x :: xs) with
  | [] => True
  | h :: _ => sched_le z h
  end.
Proof.
  intros A z item x xs Hzi Hzx.
  cbn [insert_sorted].
  destruct (sched_ltb item x); assumption.
Qed.

Theorem insert_sorted_preserves_sorted : forall {A : Type} (item : scheduled A) (xs : list (scheduled A)),
  SchedSorted xs ->
  SchedSorted (insert_sorted item xs).
Proof.
  intros A item xs Hs.
  induction Hs as [|x|x y xs Hxy Hy IH].
  - constructor.
  - cbn [insert_sorted].
    destruct (sched_ltb item x) eqn:E.
    + constructor; [apply sched_ltb_true; exact E | constructor].
    + constructor; [apply sched_ltb_false; exact E | constructor].
  - cbn [insert_sorted].
    destruct (sched_ltb item x) eqn:Ex.
    + constructor; [apply sched_ltb_true; exact Ex | constructor; assumption].
    + destruct (sched_ltb item y) eqn:Ey.
      * constructor; [apply sched_ltb_false; exact Ex|].
        constructor; [apply sched_ltb_true; exact Ey | exact Hy].
      * constructor; [exact Hxy|].
        cbn [insert_sorted] in IH.
        rewrite Ey in IH.
        exact IH.
Qed.

(* ========================================================================= *)
(* 2. Timely delivery & no premature release                                 *)
(* ========================================================================= *)

Lemma pop_ready_partition : forall {A : Type} (up_to : Z) (xs : list (scheduled A)),
  let '(ready, rest) := pop_ready up_to xs in
  xs = ready ++ rest /\
  Forall (fun x => x.(sched_deliver_ns) <= up_to) ready.
Proof.
  intros A up_to xs.
  induction xs as [|x rest IH].
  - cbn [pop_ready]. split; [reflexivity | constructor].
  - cbn [pop_ready].
    destruct (x.(sched_deliver_ns) <=? up_to) eqn:Hle.
    + destruct (pop_ready up_to rest) as [r rem].
      destruct IH as [Happ Hfa].
      rewrite Z.leb_le in Hle.
      split.
      * cbn [app]. congruence.
      * constructor; assumption.
    + split; [reflexivity | constructor].
Qed.

Lemma sched_sorted_head_le_all : forall {A : Type} (x : scheduled A) (xs : list (scheduled A)),
  SchedSorted (x :: xs) ->
  Forall (fun y => x.(sched_deliver_ns) <= y.(sched_deliver_ns)) xs.
Proof.
  intros A x xs Hs.
  revert x Hs.
  induction xs as [|y ys IH]; intros x Hs.
  - constructor.
  - inversion Hs as [| |? ? ? Hxy Hy]; subst.
    assert (Hle : x.(sched_deliver_ns) <= y.(sched_deliver_ns)).
    { destruct Hxy as [Hlt | [Heq _]]; lia. }
    constructor; [exact Hle|].
    specialize (IH y Hy).
    eapply Forall_impl; [|exact IH].
    intros z Hz. exact (Z.le_trans _ _ _ Hle Hz).
Qed.

Theorem pop_ready_no_premature : forall {A : Type} (up_to : Z) (xs : list (scheduled A)),
  SchedSorted xs ->
  let '(_, rest) := pop_ready up_to xs in
  Forall (fun x => up_to < x.(sched_deliver_ns)) rest.
Proof.
  intros A up_to xs Hs.
  induction xs as [|x rest IH].
  - cbn [pop_ready]. constructor.
  - cbn [pop_ready].
    destruct (x.(sched_deliver_ns) <=? up_to) eqn:Hle.
    + destruct (pop_ready up_to rest) as [r rem] eqn:Ep.
      apply IH.
      inversion Hs; [constructor | assumption].
    + rewrite Z.leb_gt in Hle.
      constructor; [exact Hle|].
      pose proof (sched_sorted_head_le_all x rest Hs) as Hrest.
      eapply Forall_impl; [|exact Hrest].
      intros z Hz. exact (Z.lt_le_trans _ _ _ Hle Hz).
Qed.

Lemma pop_ready_app_future : forall {A : Type} (t : Z) (xs fut : list (scheduled A)),
  Forall (fun x => t < x.(sched_deliver_ns)) fut ->
  fst (pop_ready t (xs ++ fut)) = fst (pop_ready t xs).
Proof.
  intros A t xs fut Hfut.
  induction xs as [|x rest IH].
  - cbn [app].
    destruct fut as [|y ys]; [reflexivity|].
    inversion Hfut as [|? ? Hy _]; subst.
    cbn [pop_ready].
    destruct (y.(sched_deliver_ns) <=? t) eqn:Hle.
    + rewrite Z.leb_le in Hle. lia.
    + reflexivity.
  - cbn [app pop_ready].
    destruct (x.(sched_deliver_ns) <=? t) eqn:Hle.
    + destruct (pop_ready t (rest ++ fut)) as [r1 rem1] eqn:E1.
      destruct (pop_ready t rest) as [r2 rem2] eqn:E2.
      cbn [fst] in *.
      assert (r1 = r2) as -> by exact IH.
      reflexivity.
    + reflexivity.
Qed.

(* Queue removal does not speculatively advance last_delivered_seq_exch;
   per-frame ack_feed_delivery advances it one frame at a time. *)
Theorem pop_ready_feeds_no_speculative_ack :
  forall {F A : Type} (st : sched_state F A) (up_to : Z),
  (snd (pop_ready_feeds st up_to)).(last_delivered_seq_exch) = st.(last_delivered_seq_exch) /\
  (snd (pop_ready_feeds st up_to)).(max_delivered_seq_exch) = st.(max_delivered_seq_exch).
Proof.
  intros F A st up_to.
  unfold pop_ready_feeds.
  destruct (pop_ready up_to (feeds st)).
  split; reflexivity.
Qed.

Theorem ack_feed_delivery_sets_last_seen :
  forall {F A : Type} (st : sched_state F A) (seq : Z),
  (ack_feed_delivery st seq).(last_delivered_seq_exch) = Some seq.
Proof.
  intros F A st seq. reflexivity.
Qed.

Theorem pop_ready_prefix_noninterference :
  forall {A : Type} (t : Z) (xs1 xs2 fut1 fut2 : list (scheduled A)),
  Forall (fun x => t < x.(sched_deliver_ns)) fut1 ->
  Forall (fun x => t < x.(sched_deliver_ns)) fut2 ->
  fst (pop_ready t xs1) = fst (pop_ready t xs2) ->
  fst (pop_ready t (xs1 ++ fut1)) = fst (pop_ready t (xs2 ++ fut2)).
Proof.
  intros A t xs1 xs2 fut1 fut2 Hf1 Hf2 Heq.
  rewrite (pop_ready_app_future t xs1 fut1 Hf1).
  rewrite (pop_ready_app_future t xs2 fut2 Hf2).
  exact Heq.
Qed.

Theorem prefix_delivered_seq_noninterference :
  forall {F A : Type} (t : Z) (st1 st2 : sched_state F A) (fut1 fut2 : list (scheduled F)),
  st1.(last_delivered_seq_exch) = st2.(last_delivered_seq_exch) ->
  st1.(max_delivered_seq_exch) = st2.(max_delivered_seq_exch) ->
  Forall (fun x => t < x.(sched_deliver_ns)) fut1 ->
  Forall (fun x => t < x.(sched_deliver_ns)) fut2 ->
  fst (pop_ready t st1.(feeds)) = fst (pop_ready t st2.(feeds)) ->
  let ready1 := fst (pop_ready t (st1.(feeds) ++ fut1)) in
  let ready2 := fst (pop_ready t (st2.(feeds) ++ fut2)) in
  ready1 = ready2 /\
  (fold_left (fun s f => ack_feed_delivery s f.(sched_seq_exch)) ready1 st1).(last_delivered_seq_exch) =
  (fold_left (fun s f => ack_feed_delivery s f.(sched_seq_exch)) ready2 st2).(last_delivered_seq_exch).
Proof.
  intros F A t st1 st2 fut1 fut2 Hlast Hmax Hf1 Hf2 Hpref.
  pose proof (pop_ready_prefix_noninterference t st1.(feeds) st2.(feeds) fut1 fut2 Hf1 Hf2 Hpref) as Hreq.
  split; [exact Hreq|].
  cbn zeta. rewrite Hreq.
  remember (fst (pop_ready t (feeds st2 ++ fut2))) as r eqn:Er.
  clear Hpref Hreq Hf1 Hf2 Er.
  revert st1 st2 Hlast Hmax.
  induction r as [|f rest IH]; intros st1 st2 Hlast Hmax.
  - cbn [fold_left]. exact Hlast.
  - cbn [fold_left]. apply IH; [reflexivity|].
    cbn [ack_feed_delivery max_delivered_seq_exch]. rewrite Hmax. reflexivity.
Qed.

(* ========================================================================= *)
(* 3. Temporal causality & safe_add_ns monotonicity                          *)
(* ========================================================================= *)

Lemma safe_add_ns_ge_base : forall base delta,
  base <= MachineInt.max_int ->
  base <= safe_add_ns base delta.
Proof.
  intros base delta Hmax.
  unfold safe_add_ns.
  destruct (andb (0 <=? base) (MachineInt.max_int - Z.max 0 delta <? base)) eqn:E.
  - exact Hmax.
  - lia.
Qed.

Definition FeedCausal {F : Type} (x : scheduled F) : Prop :=
  x.(sched_exch_origin_ns) <= x.(sched_deliver_ns).

Definition ActionCausal {A : Type} (x : scheduled A) : Prop :=
  x.(sched_exch_origin_ns) <= x.(sched_origin_obs_ns) /\
  x.(sched_origin_obs_ns) <= x.(sched_decision_ns) /\
  x.(sched_decision_ns) <= x.(sched_send_ns) /\
  x.(sched_send_ns) <= x.(sched_deliver_ns).

Theorem schedule_feed_at_causal : forall {F A : Type}
  (st st' : sched_state F A) (t_exch t_obs_raw seq_exch t_obs : Z) (p : F),
  schedule_feed_at st t_exch t_obs_raw seq_exch p = Some (st', t_obs) ->
  t_exch <= t_obs /\
  (st.(preserve_feed_order) = true ->
   match st.(last_feed_deliver_ns) with
   | Some prev => prev <= t_obs
   | None => True
   end).
Proof.
  intros F A st st' t_exch t_obs_raw seq_exch t_obs p H.
  unfold schedule_feed_at in H.
  destruct (t_obs_raw <? t_exch) eqn:Hlt; [discriminate|].
  rewrite Z.ltb_ge in Hlt.
  injection H as _ <-.
  destruct (st.(preserve_feed_order)); [|split; [exact Hlt | intro Hd; discriminate]].
  destruct (st.(last_feed_deliver_ns)) as [prev|].
  - split; [lia | intros _; lia].
  - split; [exact Hlt | intros _; trivial].
Qed.

Theorem schedule_action_at_causal : forall {F A : Type}
  (st st' : sched_state F A) (t_e t_o t_d t_s t_a t_out : Z) (p : A),
  schedule_action_at st t_e t_o t_d t_s t_a p = Some (st', t_out) ->
  t_e <= t_o /\ t_o <= t_d /\ t_d <= t_s /\ t_s <= t_a /\
  t_out = t_a.
Proof.
  intros F A st st' t_e t_o t_d t_s t_a t_out p H.
  unfold schedule_action_at in H.
  destruct (negb (andb (t_e <=? t_o)
                       (andb (t_o <=? t_d)
                             (andb (t_d <=? t_s) (t_s <=? t_a))))) eqn:Hok;
    [discriminate|].
  rewrite negb_false_iff in Hok.
  repeat (apply andb_prop in Hok as [? Hok]).
  rewrite !Z.leb_le in *.
  injection H as _ <-.
  lia.
Qed.

Theorem schedule_action_delay_causal : forall {F A : Type}
  (st st' : sched_state F A) (t_e t_o proc_d ord_d t_out : Z) (p : A),
  schedule_action_delay st t_e t_o proc_d ord_d p = Some (st', t_out) ->
  t_e <= t_o /\ t_o <= t_out.
Proof.
  intros F A st st' t_e t_o proc_d ord_d t_out p H.
  unfold schedule_action_delay in H.
  destruct (orb (orb (proc_d <? 0) (ord_d <? 0))
                (orb (t_o <? t_e) (MachineInt.max_int <? t_o))) eqn:Hbad;
    [discriminate|].
  apply schedule_action_at_causal in H.
  lia.
Qed.

(* ========================================================================= *)
(* 4. Event conservation (insert & pop partition)                            *)
(* ========================================================================= *)

Fixpoint occ_ids {A : Type} (xs : list (scheduled A)) : list Z :=
  match xs with
  | [] => []
  | x :: rest => x.(sched_occ_id) :: occ_ids rest
  end.

Lemma insert_sorted_occ_count : forall {A : Type} (item : scheduled A) (xs : list (scheduled A)) (id : Z),
  count_occ Z.eq_dec (occ_ids (insert_sorted item xs)) id =
  ((if Z.eq_dec item.(sched_occ_id) id then 1 else 0) + count_occ Z.eq_dec (occ_ids xs) id)%nat.
Proof.
  intros A item xs id.
  induction xs as [|x rest IH].
  - cbn [insert_sorted occ_ids count_occ].
    destruct (Z.eq_dec (sched_occ_id item) id); lia.
  - cbn [insert_sorted].
    destruct (sched_ltb item x) eqn:E.
    + cbn [occ_ids count_occ].
      destruct (Z.eq_dec (sched_occ_id item) id); destruct (Z.eq_dec (sched_occ_id x) id); lia.
    + cbn [occ_ids count_occ].
      rewrite IH.
      destruct (Z.eq_dec (sched_occ_id item) id); destruct (Z.eq_dec (sched_occ_id x) id); lia.
Qed.

Theorem pop_ready_occ_conservation : forall {A : Type} (up_to : Z) (xs : list (scheduled A)) (id : Z),
  let '(ready, rest) := pop_ready up_to xs in
  count_occ Z.eq_dec (occ_ids xs) id =
  (count_occ Z.eq_dec (occ_ids ready) id + count_occ Z.eq_dec (occ_ids rest) id)%nat.
Proof.
  intros A up_to xs id.
  pose proof (pop_ready_partition up_to xs) as Hpart.
  destruct (pop_ready up_to xs) as [ready rest].
  destruct Hpart as [Happ _].
  rewrite Happ.
  clear Happ.
  induction ready as [|x r IH].
  - reflexivity.
  - cbn [app occ_ids count_occ].
    rewrite IH.
    destruct (Z.eq_dec (sched_occ_id x) id); lia.
Qed.

(* ========================================================================= *)
(* 5. Equal-time tie-breaking specification                                  *)
(* ========================================================================= *)

Theorem next_due_spec : forall {F A : Type} (st : sched_state F A) (up_to : Z),
  match next_due st up_to with
  | DueAction ta =>
      exists a rest_a,
        st.(actions) = a :: rest_a /\
        a.(sched_deliver_ns) = ta /\
        ta <= up_to /\
        (forall f rest_f, st.(feeds) = f :: rest_f -> ta <= f.(sched_deliver_ns))
  | DueFeed tf =>
      exists f rest_f,
        st.(feeds) = f :: rest_f /\
        f.(sched_deliver_ns) = tf /\
        tf <= up_to /\
        (forall a rest_a, st.(actions) = a :: rest_a ->
          up_to < a.(sched_deliver_ns) \/ tf < a.(sched_deliver_ns))
  | DueNone =>
      (forall a rest_a, st.(actions) = a :: rest_a -> up_to < a.(sched_deliver_ns)) /\
      (forall f rest_f, st.(feeds) = f :: rest_f -> up_to < f.(sched_deliver_ns))
  end.
Proof.
  intros F A st up_to.
  unfold next_due, next_action_deliver_ns, next_feed_deliver_ns.
  destruct (st.(actions)) as [|a rest_a]; destruct (st.(feeds)) as [|f rest_f].
  - split; intros; discriminate.
  - destruct (sched_deliver_ns f <=? up_to) eqn:Hf.
    + rewrite Z.leb_le in Hf.
      exists f, rest_f. split; [reflexivity | split; [reflexivity | split; [exact Hf | intros; discriminate]]].
    + rewrite Z.leb_gt in Hf.
      split; [intros; discriminate | intros f0 r0 H; injection H as <- _; exact Hf].
  - destruct (sched_deliver_ns a <=? up_to) eqn:Ha.
    + rewrite Z.leb_le in Ha.
      exists a, rest_a. split; [reflexivity | split; [reflexivity | split; [exact Ha | intros; discriminate]]].
    + rewrite Z.leb_gt in Ha.
      split; [intros a0 r0 H; injection H as <- _; exact Ha | intros; discriminate].
  - destruct (andb (sched_deliver_ns a <=? up_to)
                   (sched_deliver_ns a <=? sched_deliver_ns f)) eqn:Ha.
    + apply andb_prop in Ha as [Ha1 Ha2].
      rewrite Z.leb_le in Ha1, Ha2.
      exists a, rest_a. split; [reflexivity | split; [reflexivity | split; [exact Ha1 |]]].
      intros f0 r0 H; injection H as <- _; exact Ha2.
    + destruct (sched_deliver_ns f <=? up_to) eqn:Hf.
      * rewrite Z.leb_le in Hf.
        exists f, rest_f. split; [reflexivity | split; [reflexivity | split; [exact Hf |]]].
        intros a0 r0 H; injection H as <- _.
        apply andb_false_elim in Ha as [Ha1 | Ha2].
        -- left. rewrite Z.leb_gt in Ha1. exact Ha1.
        -- right. rewrite Z.leb_gt in Ha2. exact Ha2.
      * rewrite Z.leb_gt in Hf.
        apply andb_false_elim in Ha as [Ha1 | Ha2].
        -- rewrite Z.leb_gt in Ha1.
           split; intros ? ? H; injection H as <- _; lia.
        -- rewrite Z.leb_gt in Ha2.
           split; intros ? ? H; injection H as <- _; lia.
Qed.
