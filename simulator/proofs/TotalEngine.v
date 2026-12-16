From Coq Require Import ZArith List.
Require Import proofs.Models.
Require Import proofs.MarketBook.
Require Import proofs.TreeBook.
Require Import proofs.TreeRefinement.
Require Import proofs.UniqueSide.
Require Import proofs.ValidMessageDecider.

Import ListNotations.
Open Scope Z_scope.

Lemma book_equiv_sym : forall b1 b2, book_equiv b1 b2 -> book_equiv b2 b1.
Proof.
  intros b1 b2 [Ho [Hb Ha]]. split; [symmetry; exact Ho|].
  split; intros k; symmetry; [apply Hb | apply Ha].
Qed.

(* Step A: Guarded engine using the existing decider (tree_check_valid_message). *)

Definition default_delta (msg : message) : queue_position_delta :=
  {| delta_side := msg.(direction); delta_price := msg.(order_val).(price);
     delta_val := 0%Z; start_queue_position := 0%Z |}.

Definition tree_guarded_step (check : tree_book -> message -> bool)
                             (tb : tree_book) (msg : message)
  : tree_book * queue_position_delta * bool :=
  if check tb msg then (tree_process_message tb msg, true)
  else ((tb, default_delta msg), false).

Theorem tree_guarded_step_valid : forall tb msg,
  ValidTreeBook tb ->
  ValidTreeBook (fst (fst (tree_guarded_step tree_check_valid_message tb msg))).
Proof.
  intros tb msg Hv.
  unfold tree_guarded_step.
  destruct (tree_check_valid_message tb msg) eqn:E.
  - cbn [fst]. apply tree_process_message_valid; [exact Hv|].
    apply (tree_check_valid_message_correct tb msg Hv). exact E.
  - cbn [fst]. exact Hv.
Qed.

Fixpoint tree_guarded_run (check : tree_book -> message -> bool)
                          (tb : tree_book) (msgs : list message) : tree_book :=
  match msgs with
  | [] => tb
  | m :: ms => tree_guarded_run check (fst (fst (tree_guarded_step check tb m))) ms
  end.

Theorem tree_guarded_run_valid : forall msgs tb,
  ValidTreeBook tb ->
  ValidTreeBook (tree_guarded_run tree_check_valid_message tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hv.
  - exact Hv.
  - cbn [tree_guarded_run].
    apply IH.
    apply tree_guarded_step_valid.
    exact Hv.
Qed.

Corollary tree_guarded_run_from_empty_valid : forall msgs,
  ValidTreeBook (tree_guarded_run tree_check_valid_message tree_empty msgs).
Proof.
  intros msgs.
  apply tree_guarded_run_valid, tree_empty_valid.
Qed.

Fixpoint accepted (check : tree_book -> message -> bool)
                  (tb : tree_book) (msgs : list message) : list message :=
  match msgs with
  | [] => []
  | m :: ms =>
      if check tb m
      then m :: accepted check (fst (tree_process_message tb m)) ms
      else accepted check tb ms
  end.

Theorem tree_guarded_run_is_run_of_accepted : forall msgs tb,
  ValidTreeBook tb ->
  tree_guarded_run tree_check_valid_message tb msgs
    = tree_run tb (accepted tree_check_valid_message tb msgs)
  /\ ValidTrace tb (accepted tree_check_valid_message tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hv.
  - split; [reflexivity | exact I].
  - cbn [tree_guarded_run accepted].
    unfold tree_guarded_step.
    destruct (tree_check_valid_message tb m) eqn:E.
    + cbn [fst].
      assert (Hm : ValidMessage (abs_book tb) m).
      { apply (tree_check_valid_message_correct tb m Hv). exact E. }
      assert (Hv' : ValidTreeBook (fst (tree_process_message tb m))).
      { apply tree_process_message_valid; assumption. }
      destruct (IH (fst (tree_process_message tb m)) Hv') as [Hrun Htr].
      cbn [tree_run].
      split.
      * exact Hrun.
      * split; [exact Hm | exact Htr].
    + cbn [fst].
      apply IH. exact Hv.
Qed.


(* ========================================================================= *)
(* Step D: Total engine with the cheap decider (tree_check_cheap)            *)
(* ========================================================================= *)

Definition tree_check_safe (tb : tree_book) (msg : message) : bool :=
  tree_check_cheap tb msg && no_overflow_check tb msg.

Definition tree_safe_process_message (tb : tree_book) (msg : message)
  : tree_book * queue_position_delta * bool :=
  tree_guarded_step tree_check_safe tb msg.

Definition SafeTreeBook (tb : tree_book) : Prop :=
  ValidTreeBook tb /\ UniqueSide (abs_book tb).

Lemma tree_empty_safe : SafeTreeBook tree_empty.
Proof.
  split; [apply tree_empty_valid |].
  apply (UniqueSide_equiv _ _ abs_empty).
  apply empty_unique_side.
Qed.

Theorem tree_safe_step_valid : forall tb msg,
  SafeTreeBook tb ->
  SafeTreeBook (fst (fst (tree_safe_process_message tb msg))).
Proof.
  intros tb msg [Hv Hus].
  unfold tree_safe_process_message, tree_guarded_step, tree_check_safe.
  destruct (tree_check_cheap tb msg && no_overflow_check tb msg) eqn:E.
  - cbn [fst].
    rewrite Bool.andb_true_iff in E. destruct E as [Echeap _].
    assert (Hm : ValidMessage (abs_book tb) msg).
    { apply (tree_check_cheap_correct tb msg Hv Hus). exact Echeap. }
    split.
    + apply tree_process_message_valid; assumption.
    + destruct (tree_process_message_refines tb msg Hv Hm) as [Heq _].
      apply (UniqueSide_equiv _ _ Heq).
      apply (process_message_unique_side (abs_book tb) msg (proj1 Hv) Hus Hm).
  - cbn [fst].
    split; assumption.
Qed.

Theorem tree_safe_run_valid : forall msgs tb,
  SafeTreeBook tb ->
  SafeTreeBook (tree_guarded_run tree_check_safe tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hsafe.
  - exact Hsafe.
  - cbn [tree_guarded_run].
    apply IH.
    apply (tree_safe_step_valid tb m Hsafe).
Qed.

Corollary tree_safe_run_from_empty_valid : forall msgs,
  SafeTreeBook (tree_guarded_run tree_check_safe tree_empty msgs).
Proof.
  intros msgs.
  apply tree_safe_run_valid, tree_empty_safe.
Qed.

Theorem tree_safe_run_is_run_of_accepted : forall msgs tb,
  SafeTreeBook tb ->
  tree_guarded_run tree_check_safe tb msgs
    = tree_run tb (accepted tree_check_safe tb msgs)
  /\ ValidTrace tb (accepted tree_check_safe tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb [Hv Hus].
  - split; [reflexivity | exact I].
  - cbn [tree_guarded_run accepted].
    unfold tree_guarded_step, tree_check_safe.
    destruct (tree_check_cheap tb m && no_overflow_check tb m) eqn:E.
    + cbn [fst].
      rewrite Bool.andb_true_iff in E. destruct E as [Echeap _].
      assert (Hm : ValidMessage (abs_book tb) m).
      { apply (tree_check_cheap_correct tb m Hv Hus). exact Echeap. }
      assert (Hstep_safe : SafeTreeBook (fst (tree_process_message tb m))).
      { split.
        - apply tree_process_message_valid; assumption.
        - destruct (tree_process_message_refines tb m Hv Hm) as [Heq _].
          apply (UniqueSide_equiv _ _ Heq).
          apply (process_message_unique_side (abs_book tb) m (proj1 Hv) Hus Hm). }
      destruct (IH (fst (tree_process_message tb m)) Hstep_safe) as [Hrun Htr].
      cbn [tree_run].
      split.
      * exact Hrun.
      * split; [exact Hm | exact Htr].
    + cbn [fst].
      apply IH. split; assumption.
Qed.

(* ========================================================================= *)
(* Snapshot initialization: guarded injection of initial ask/bid orders      *)
(* ========================================================================= *)

Definition init_order_msg (dir : side) (o : Models.order) : message :=
  {| event_type_val := Submit; direction := dir; time_ns := 0%Z; order_val := o |}.

Fixpoint tree_init_side (dir : side) (tb : tree_book) (ords : list Models.order) : option tree_book :=
  match ords with
  | [] => Some tb
  | o :: rest =>
      if orb (Z.leb o.(price) 0%Z) (Z.leb o.(size) 0%Z) then None
      else
        let '(tb', _, acc) := tree_safe_process_message tb (init_order_msg dir o) in
        if acc then tree_init_side dir tb' rest else None
  end.

Definition tree_init_from_orders (asks bids : list Models.order) : option tree_book :=
  match tree_init_side Sell tree_empty asks with
  | None => None
  | Some tb_asks => tree_init_side Buy tb_asks bids
  end.

Lemma tree_init_side_safe : forall dir ords tb tb',
  SafeTreeBook tb ->
  tree_init_side dir tb ords = Some tb' ->
  SafeTreeBook tb'.
Proof.
  induction ords as [|o rest IH]; intros tb tb' Hsafe Hinit.
  - cbn [tree_init_side] in Hinit. injection Hinit as <-. exact Hsafe.
  - cbn [tree_init_side] in Hinit.
    destruct (orb (Z.leb o.(price) 0%Z) (Z.leb o.(size) 0%Z)) eqn:Hpos; [discriminate|].
    destruct (tree_safe_process_message tb (init_order_msg dir o)) as [[tb'' d] acc] eqn:E.
    destruct acc; [|discriminate].
    apply (IH tb'' tb'); [|exact Hinit].
    pose proof (tree_safe_step_valid tb (init_order_msg dir o) Hsafe) as Hstep.
    rewrite E in Hstep. exact Hstep.
Qed.

Theorem tree_init_from_orders_safe : forall asks bids tb,
  tree_init_from_orders asks bids = Some tb ->
  SafeTreeBook tb.
Proof.
  intros asks bids tb Hinit.
  unfold tree_init_from_orders in Hinit.
  destruct (tree_init_side Sell tree_empty asks) as [tb_asks|] eqn:Hasks; [|discriminate].
  apply (tree_init_side_safe Buy bids tb_asks tb); [|exact Hinit].
  apply (tree_init_side_safe Sell asks tree_empty tb_asks); [apply tree_empty_safe | exact Hasks].
Qed.

Theorem tree_init_then_run_safe : forall asks bids tb msgs,
  tree_init_from_orders asks bids = Some tb ->
  SafeTreeBook (tree_guarded_run tree_check_safe tb msgs) /\
  tree_guarded_run tree_check_safe tb msgs = tree_run tb (accepted tree_check_safe tb msgs) /\
  ValidTrace tb (accepted tree_check_safe tb msgs).
Proof.
  intros asks bids tb msgs Hinit.
  pose proof (tree_init_from_orders_safe asks bids tb Hinit) as Hsafe.
  split; [apply tree_safe_run_valid; exact Hsafe|].
  apply tree_safe_run_is_run_of_accepted; exact Hsafe.
Qed.
