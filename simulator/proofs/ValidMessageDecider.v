From Coq Require Import ZArith List Lia Bool SetoidList.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.
Require Import proofs.SizeAugmentedQueueProofs.
Require Import proofs.TreeBook.
Require Import proofs.TreeRefinement.
Require Import proofs.UniqueSide.

Import ListNotations.
Open Scope Z_scope.

(* tree_check_valid_message decides ValidMessage on a valid tree book. *)

Lemma tree_queue_has_iff : forall q oid,
  TreeValidQueue q ->
  (tree_queue_has q oid = true <-> In oid (map fst (rev (queue_rev_list q)))).
Proof.
  intros q oid Hvq. unfold tree_queue_has.
  destruct (SQ.OrderMap.find oid (id_to_seq q)) as [seq|] eqn:E.
  - split; [intros _ | reflexivity].
    destruct Hvq as [Hbst [_ [_ Hmap]]].
    assert (Hat : tree_oid_at (q_tree q) seq oid = true) by (apply Hmap; exact E).
    destruct (flat_decompose _ seq oid Hbst Hat) as [A [s [B [Hf _]]]].
    rewrite queue_fifo, posify_fst, Hf, map_app. apply in_or_app. right. left. reflexivity.
  - split; [discriminate|]. intro Hin. exfalso.
    apply in_map_iff in Hin. destruct Hin as [[o p] [Ho Hin]]. cbn [fst] in Ho. subst o.
    apply in_rev in Hin. exact (oid_not_in_id_to_seq_not_in_list q oid Hvq E p Hin).
Qed.

Lemma find_in_elements : forall (A : Type) (m : PM.t A) p l,
  PM.find p m = Some l <-> In (p, l) (PM.elements m).
Proof.
  intros A m p l. rewrite <- PF.find_mapsto_iff, PF.elements_mapsto_iff, InA_alt.
  split.
  - intros [[p' l'] [[Hk Hv] Hin]]. cbn in Hk, Hv. subst. exact Hin.
  - intro Hin. exists (p, l). split; [split; reflexivity | exact Hin].
Qed.

Lemma tree_rests_on_iff : forall same opp pr oid,
  LevelsOK same -> LevelsOK opp ->
  (tree_rests_on same opp pr oid = true <->
   exists lvl, PM.find pr (PM.map abs_level same) = Some lvl /\
               In oid (map fst (rev (queue_rev lvl))) /\
               (forall p l, PM.find p (PM.map abs_level opp) = Some l ->
                            ~ In oid (map fst (rev (queue_rev l))))).
Proof.
  intros same opp pr oid Hs Ho. unfold tree_rests_on.
  rewrite andb_true_iff, forallb_forall. split.
  - intros [Hhas Hopp]. destruct (PM.find pr same) as [l|] eqn:Hf; [|discriminate].
    exists (abs_level l). split; [rewrite PF.map_o, Hf; reflexivity|]. split.
    + cbn [abs_level queue_rev]. apply tree_queue_has_iff; [apply (Hs _ _ Hf) | exact Hhas].
    + intros p l' Hf'. rewrite PF.map_o in Hf'.
      destruct (PM.find p opp) as [l0|] eqn:Hf0; [|discriminate].
      cbn [option_map] in Hf'. injection Hf' as <-. cbn [abs_level queue_rev]. intro Hin.
      apply (tree_queue_has_iff _ _ (proj1 (Ho _ _ Hf0))) in Hin.
      specialize (Hopp (p, l0) (proj1 (find_in_elements _ _ _ _) Hf0)). cbn [snd] in Hopp.
      rewrite Hin in Hopp. discriminate.
  - intros [lvl [Hf [Hin Hopp]]]. rewrite PF.map_o in Hf.
    destruct (PM.find pr same) as [l|] eqn:Hfs; [|discriminate].
    cbn [option_map] in Hf. injection Hf as <-. cbn [abs_level queue_rev] in Hin. split.
    + apply tree_queue_has_iff; [apply (Hs _ _ Hfs) | exact Hin].
    + intros [p l0] Hel. cbn [snd]. apply find_in_elements in Hel.
      destruct (tree_queue_has (tl_queue l0) oid) eqn:Hh; [|reflexivity]. exfalso.
      apply (Hopp p (abs_level l0)); [rewrite PF.map_o, Hel; reflexivity|].
      cbn [abs_level queue_rev]. apply tree_queue_has_iff; [apply (Ho _ _ Hel) | exact Hh].
Qed.

Lemma tree_check_active_message_correct : forall tb msg,
  ValidTreeBook tb ->
  (tree_check_active_message tb msg = true <-> ValidActiveMessage (abs_book tb) msg).
Proof.
  intros tb msg [_ [Hb Ha]].
  unfold tree_check_active_message, ValidActiveMessage.
  rewrite andb_true_iff, Z.leb_le, tree_target_abs.
  apply and_iff_compat_l.
  pose proof (tree_rests_on_iff (tb_asks tb) (tb_bids tb)) as Hsell.
  pose proof (tree_rests_on_iff (tb_bids tb) (tb_asks tb)) as Hbuy.
  destruct (event_type_val msg);
    try (cbn [abs_book orders];
         destruct (OM.find (id (order_val msg)) (tb_orders tb));
         (split; [reflexivity || discriminate | reflexivity || discriminate]));
    try tauto;
    (destruct (MarketBook.get_target_order_details (abs_book tb) msg) as [[[oid|] qty] full];
     [|split; [discriminate | contradiction]];
     cbn [abs_book orders bids asks];
     destruct (OM.find oid (tb_orders tb)) as [ord|];
     [|split; [discriminate | intros [ord' [Hf _]]; discriminate]];
     rewrite andb_true_iff, Z.leb_le;
     split;
     [ intros [Hsz Hside]; exists ord; split; [reflexivity|]; split; [exact Hsz|];
       destruct (direction msg);
       [apply (Hbuy (price ord) oid Hb Ha) | apply (Hsell (price ord) oid Ha Hb)]; exact Hside
     | intros [ord' [Hf [Hsz Hside]]]; injection Hf as <-; split; [exact Hsz|];
       destruct (direction msg);
       [apply (Hbuy (price ord) oid Hb Ha) | apply (Hsell (price ord) oid Ha Hb)]; exact Hside ]).
Qed.

Theorem tree_check_valid_message_correct : forall tb msg,
  ValidTreeBook tb ->
  (tree_check_valid_message tb msg = true <-> ValidMessage (abs_book tb) msg).
Proof.
  intros tb msg Hv. unfold tree_check_valid_message, ValidMessage.
  destruct (event_type_val msg);
    first [apply tree_check_active_message_correct; exact Hv | split; auto].
Qed.

Lemma tree_rests_on_cheap : forall same opp pr oid,
  LevelsOK same -> LevelsOK opp ->
  UniqueSide {| orders := OM.empty Models.order; bids := PM.map abs_level same; asks := PM.map abs_level opp |} ->
  match PM.find pr same with
  | Some l => tree_queue_has l.(tl_queue) oid
  | None => false
  end = tree_rests_on same opp pr oid.
Proof.
  intros same opp pr oid Hs Ho Hus.
  unfold tree_rests_on.
  destruct (PM.find pr same) as [l|] eqn:Hfl; [|reflexivity].
  destruct (tree_queue_has (tl_queue l) oid) eqn:Hhas; [|reflexivity].
  cbn [andb]. symmetry.
  rewrite forallb_forall.
  intros [p l0] Hel. cbn [snd].
  apply find_in_elements in Hel.
  destruct (tree_queue_has (tl_queue l0) oid) eqn:Hhas0; [|reflexivity].
  exfalso.
  assert (Hin_same : In oid (map fst (rev (queue_rev (abs_level l))))).
  { cbn [abs_level queue_rev]. apply tree_queue_has_iff; [apply (Hs _ _ Hfl) | exact Hhas]. }
  assert (Hin_opp : In oid (map fst (rev (queue_rev (abs_level l0))))).
  { cbn [abs_level queue_rev]. apply tree_queue_has_iff; [apply (Ho _ _ Hel) | exact Hhas0]. }
  apply (Hus oid). split.
  - exists pr, (abs_level l). split; [|exact Hin_same].
    cbn [bids]. rewrite PF.map_o, Hfl. reflexivity.
  - exists p, (abs_level l0). split; [|exact Hin_opp].
    cbn [asks]. rewrite PF.map_o, Hel. reflexivity.
Qed.

Lemma UniqueSide_swap : forall om bids asks,
  UniqueSide {| orders := om; bids := asks; asks := bids |} ->
  UniqueSide {| orders := om; bids := bids; asks := asks |}.
Proof.
  intros om bids asks Hus oid [Hqb Hqa].
  apply (Hus oid). split; [exact Hqa | exact Hqb].
Qed.

Theorem tree_check_cheap_correct : forall tb msg,
  ValidTreeBook tb -> UniqueSide (abs_book tb) ->
  (tree_check_cheap tb msg = true <-> ValidMessage (abs_book tb) msg).
Proof.
  intros tb msg Hv Hus.
  assert (Heq : tree_check_cheap tb msg = tree_check_valid_message tb msg).
  { unfold tree_check_cheap, tree_check_valid_message.
    destruct (event_type_val msg); try reflexivity;
    unfold tree_check_cheap_active, tree_check_active_message;
    try reflexivity;
    (destruct (0 <=? size (order_val msg))%Z; [|reflexivity]);
    (destruct (tree_get_target_order_details tb msg) as [[[oid|] qty] full]; [|reflexivity]);
    (destruct (OM.find oid (tb_orders tb)) as [ord|]; [|reflexivity]);
    (destruct (0 <=? size ord)%Z; [|reflexivity]);
    destruct Hv as [Hvb [Hb Ha]];
    (destruct (direction msg) eqn:Hdir;
     [ rewrite (tree_rests_on_cheap (tb_bids tb) (tb_asks tb) (price ord) oid Hb Ha Hus); reflexivity
     | assert (Hus_swap : UniqueSide {| orders := OM.empty Models.order; bids := PM.map abs_level (tb_asks tb); asks := PM.map abs_level (tb_bids tb) |}) by (apply UniqueSide_swap; exact Hus);
       rewrite (tree_rests_on_cheap (tb_asks tb) (tb_bids tb) (price ord) oid Ha Hb Hus_swap); reflexivity ]).
  }
  rewrite Heq.
  apply tree_check_valid_message_correct.
  exact Hv.
Qed.
