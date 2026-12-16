From Coq Require Import ZArith List Lia.
Import ListNotations.
Require Import proofs.Models proofs.MarketBook proofs.SizeAugmentedQueue proofs.SizeAugmentedQueueProofs.

(* Why tree_cancel_equiv needs its full-removal size hypothesis.
   Without it, fully removing an order with remove_qty different from its resting size
   makes the tree queue and the list specification disagree on later queue positions.
   q0 = [oid 7 (size 5); oid 8 (size 2)], full removal of oid 7 with remove_qty = 3:
     tree  : [(8, 0)]
     list  : [(8, 2)]                                                                   *)
Open Scope Z_scope.

Definition q0 : queue_t :=
  SizeAugmentedQueue.enqueue 8 2 (SizeAugmentedQueue.enqueue 7 5 SizeAugmentedQueue.empty).


From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Module F := FMapFacts.WFacts_fun Z_as_OT SizeAugmentedQueue.OrderMap.

Lemma q0_map : forall oid, SizeAugmentedQueue.OrderMap.find oid q0.(id_to_seq) =
  if Z.eq_dec oid 8 then Some 1 else if Z.eq_dec oid 7 then Some 0 else None.
Proof.
  intro oid. unfold q0, SizeAugmentedQueue.enqueue, SizeAugmentedQueue.empty; simpl.
  rewrite !F.add_o, F.empty_o.
  destruct (Z_as_OT.eq_dec 8 oid), (Z.eq_dec oid 8), (Z_as_OT.eq_dec 7 oid), (Z.eq_dec oid 7);
    unfold Z_as_OT.eq in *; subst; try lia; reflexivity.
Qed.

Lemma q0_valid : ValidQueue q0.
Proof.
  unfold ValidQueue. split; [|split; [|split]].
  - vm_compute. repeat split; repeat constructor; lia.
  - vm_compute. repeat split; lia.
  - vm_compute. repeat constructor; lia.
  - intros oid seq. rewrite q0_map.
    replace (q_tree q0) with (Node 2 0 7 5 7 Leaf (Node 1 1 8 2 2 Leaf Leaf)) by (vm_compute; reflexivity).
    simpl.
    destruct (Z.eq_dec oid 8), (Z.eq_dec oid 7); subst; try lia;
    destruct (Z.eqb_spec seq 0), (Z.ltb_spec seq 0), (Z.eqb_spec seq 1), (Z.ltb_spec seq 1); subst;
    simpl; split; intro Hq; try discriminate; try (inversion Hq; subst); try lia; try reflexivity;
    try (apply Z.eqb_eq in Hq; lia).
all: exfalso; destruct oid as [|p|p]; try discriminate; apply Pos.eqb_eq in Hq; subst; lia.
Qed.

Theorem tree_cancel_equiv_needs_size_hypothesis :
  ~ (forall (q : queue_t) (oid remove_qty : Z) (is_full_remove : bool),
      ValidQueue q ->
      let '(q', delta, start_pos) := SizeAugmentedQueue.cancel oid remove_qty is_full_remove q in
      let '(l', delta_l, start_pos_l) := MarketBook.cancel_queue oid remove_qty is_full_remove (queue_rev_list q) in
      queue_rev_list q' = l' /\ delta = delta_l /\ start_pos = start_pos_l).
Proof.
  intro H. specialize (H q0 7 3 true q0_valid). vm_compute in H. destruct H as [H _]. discriminate H.
Qed.
