From Coq Require Import ZArith List Lia Bool.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.
Require Import proofs.SizeAugmentedQueueProofs.
Require Import proofs.DeltaSoundness.
Require Import proofs.TreeBook.

Import ListNotations.
Open Scope Z_scope.

(* Refinement of the list engine (MarketBook.process_message) by the tree engine
   (TreeBook.tree_process_message).

   abs_book maps a tree book to the list book it represents. The main results:
     tree_process_message_refines : one tree step, abstracted, equals one list step
                                    on the abstracted book, with the same delta;
     tree_process_message_valid   : ValidTreeBook is preserved;
     tree_run_valid               : ... along any valid message trace from tree_empty. *)

Module PM := MarketBook.PriceMap.
Module OM := MarketBook.OrderMap.
Module PF := MarketBook.PriceMapFacts.
Module SQ := SizeAugmentedQueue.

Notation TreeValidQueue := SizeAugmentedQueueProofs.ValidQueue.
Notation ListValidQueue := MarketBook.ValidQueue.

(* ======================================================== *)
(* Queue level                                               *)
(* ======================================================== *)

Lemma tree_size_sumsz : forall t, valid_sizes t -> tree_size t = sumsz (flat t).
Proof.
  intros t H. pose proof (queue_rev_list_go_pos t [] 0 H) as Hp.
  rewrite go_flat in Hp. simpl in Hp. lia.
Qed.

(* The abstract queue, read front to back, is the in-order traversal with running positions. *)
Lemma queue_fifo : forall q, rev (queue_rev_list q) = posify 0 (flat (q_tree q)).
Proof.
  intros q. unfold queue_rev_list. rewrite go_flat. simpl.
  rewrite app_nil_r, rev_involutive. reflexivity.
Qed.

Lemma posify_length : forall L pos, length (posify pos L) = length L.
Proof. induction L as [|[[k o] s] L IH]; intros pos; simpl; [reflexivity|]. rewrite IH. reflexivity. Qed.

Lemma is_empty_refines : forall q,
  MarketBook.queue_is_empty (queue_rev_list q) = SQ.is_empty q.
Proof.
  intros [t m n]. unfold SQ.is_empty, queue_rev_list. simpl q_tree. rewrite go_flat. simpl fst.
  destruct t as [|h k o s ss l r]; [reflexivity|].
  destruct (rev (posify 0 (flat (Node h k o s ss l r))) ++ []) eqn:E; [|reflexivity].
  exfalso. apply (f_equal (@length _)) in E.
  rewrite app_length, rev_length, posify_length in E. simpl in E.
  rewrite app_length in E. simpl in E. lia.
Qed.

(* Every tree node carries the size recorded for its order in the orders map. *)
Definition linked (om : OM.t Models.order) (L : list (Z * Z * Z)) : Prop :=
  forall k o s, In (k, o, s) L -> exists ord, OM.find o om = Some ord /\ size ord = s.

Lemma posify_link : forall L om pos,
  ListValidQueue om (posify pos L) pos ->
  MarketBook.queue_volume om (posify pos L) = sumsz L ->
  linked om L.
Proof.
  induction L as [|[[k o] s] L IH]; intros om pos Hv Hq k' o' s' Hin.
  - contradiction.
  - cbn [posify MarketBook.ValidQueue MarketBook.queue_volume sumsz] in Hv, Hq.
    destruct Hv as [_ [ord [Hf Hv]]]. rewrite Hf in Hq.
    assert (Hs : size ord = s).
    { destruct L as [|[[k2 o2] s2] L2].
      - simpl in Hq. lia.
      - cbn [posify MarketBook.ValidQueue] in Hv. destruct Hv as [Hpos _]. lia. }
    rewrite Hs in Hv.
    destruct Hin as [Heq | Hin].
    + inversion Heq; subst. exists ord. split; [exact Hf | reflexivity].
    + refine (IH om (pos + s) Hv _ k' o' s' Hin). lia.
Qed.

Lemma keep_key_other : forall seq (P : Z -> Prop) L,
  (forall k o s, In (k, o, s) L -> P k) -> (forall k, P k -> k <> seq) ->
  forall x, In x L -> keep_key seq x = true.
Proof.
  intros seq P L HL HP [[k o] s] Hin. simpl.
  destruct (Z.eqb_spec k seq) as [E|E]; [|reflexivity].
  exfalso. exact (HP k (HL _ _ _ Hin) E).
Qed.

Lemma upd_key_other : forall seq rq (P : Z -> Prop) L,
  (forall k o s, In (k, o, s) L -> P k) -> (forall k, P k -> k <> seq) ->
  forall x, In x L -> upd_key seq rq x = x.
Proof.
  intros seq rq P L HL HP [[k o] s] Hin. simpl.
  destruct (Z.eqb_spec k seq) as [E|E]; [|reflexivity].
  exfalso. exact (HP k (HL _ _ _ Hin) E).
Qed.

Lemma sumsz_delete : forall t seq oid s,
  BST t -> tree_oid_at t seq oid = true -> tree_sz_at t seq = Some s ->
  sumsz (flat (delete_tree t seq)) = sumsz (flat t) - s.
Proof.
  intros t seq oid s Hbst Hat Hsz.
  destruct (flat_decompose t seq oid Hbst Hat) as [A [s' [B [Hf [HA [HB Hsz']]]]]].
  rewrite Hsz in Hsz'. inversion Hsz'; subst s'.
  rewrite flat_delete by exact Hbst. rewrite Hf, filter_app. cbn [filter keep_key].
  rewrite Z.eqb_refl. cbn [negb].
  rewrite (filter_id_keys (keep_key seq) A)
    by (apply keep_key_other with (P := fun k => k < seq); [exact HA | intros; lia]).
  rewrite (filter_id_keys (keep_key seq) B)
    by (apply keep_key_other with (P := fun k => k > seq); [exact HB | intros; lia]).
  rewrite !sumsz_app. simpl. lia.
Qed.

Lemma sumsz_update : forall t seq oid rq,
  BST t -> tree_oid_at t seq oid = true ->
  sumsz (flat (update_size_tree t seq rq)) = sumsz (flat t) - rq.
Proof.
  intros t seq oid rq Hbst Hat.
  destruct (flat_decompose t seq oid Hbst Hat) as [A [s [B [Hf [HA [HB _]]]]]].
  rewrite flat_update by exact Hbst. rewrite Hf, map_app. cbn [map upd_key].
  rewrite Z.eqb_refl.
  rewrite (map_id_keys (upd_key seq rq) A)
    by (apply upd_key_other with (P := fun k => k < seq); [exact HA | intros; lia]).
  rewrite (map_id_keys (upd_key seq rq) B)
    by (apply upd_key_other with (P := fun k => k > seq); [exact HB | intros; lia]).
  rewrite !sumsz_app. simpl. lia.
Qed.

(* ======================================================== *)
(* Price level                                               *)
(* ======================================================== *)

Definition abs_level (l : tree_level) : MarketBook.price_level :=
  {| total_volume := tl_volume l; queue_rev := queue_rev_list (tl_queue l) |}.

Definition TreeLevelOK (l : tree_level) : Prop :=
  TreeValidQueue (tl_queue l) /\ tl_volume l = tree_size (q_tree (tl_queue l)).

Lemma level_linked : forall om l p,
  TreeLevelOK l -> ValidLevel om (abs_level l) p ->
  linked om (flat (q_tree (tl_queue l))).
Proof.
  intros om l p [Hvq Hvol] [Hq [_ [Hqv _]]].
  cbn [abs_level queue_rev total_volume] in Hq, Hqv. rewrite queue_fifo in Hq, Hqv.
  apply posify_link with (pos := 0); [exact Hq|].
  rewrite Hqv, Hvol. apply tree_size_sumsz. apply Hvq.
Qed.

Lemma level_reduction_refines : forall l oid qty full seq s,
  TreeLevelOK l ->
  SQ.OrderMap.find oid (id_to_seq (tl_queue l)) = Some seq ->
  tree_sz_at (q_tree (tl_queue l)) seq = Some s ->
  (full = true -> qty = s) ->
  forall l' d sp, tree_apply_queue_reduction oid qty l full = (l', d, sp) ->
  MarketBook.apply_queue_reduction oid qty (abs_level l) full = (abs_level l', d, sp) /\
  TreeLevelOK l'.
Proof.
  intros l oid qty full seq s [Hvq Hvol] Hfind Hsz Hfull l' d sp Hred.
  unfold tree_apply_queue_reduction in Hred.
  assert (Hhyp : full = true -> forall seq0,
            SQ.OrderMap.find oid (id_to_seq (tl_queue l)) = Some seq0 ->
            tree_sz_at (q_tree (tl_queue l)) seq0 = Some qty).
  { intros Hf seq0 H0. rewrite Hfind in H0. inversion H0; subst seq0.
    rewrite Hsz, (Hfull Hf). reflexivity. }
  pose proof (tree_cancel_equiv (tl_queue l) oid qty full Hvq Hhyp) as Heq.
  pose proof (cancel_valid (tl_queue l) oid qty full Hvq) as Hcv.
  destruct (SQ.cancel oid qty full (tl_queue l)) as [[q' d'] sp'] eqn:Hc.
  inversion Hred; subst l' d' sp'. clear Hred.
  destruct (MarketBook.cancel_queue oid qty full (queue_rev_list (tl_queue l))) as [[lq dl] spl] eqn:Hcl.
  destruct Heq as [H1 [H2 H3]]. subst lq dl spl.
  split.
  - unfold MarketBook.apply_queue_reduction. cbn [abs_level queue_rev total_volume].
    rewrite Hcl. reflexivity.
  - split; [exact Hcv|].
    cbn [tl_volume tl_queue].
    destruct Hvq as [Hbst [Hsizes [_ Hmap]]].
    assert (Hat : tree_oid_at (q_tree (tl_queue l)) seq oid = true) by (apply Hmap; exact Hfind).
    unfold SQ.cancel in Hc. rewrite Hfind in Hc.
    destruct full; inversion Hc; subst q'; cbn [q_tree].
    + rewrite tree_size_sumsz by (apply valid_sizes_delete_tree; exact Hsizes).
      rewrite (sumsz_delete _ seq oid s Hbst Hat Hsz).
      rewrite Hvol, (tree_size_sumsz _ Hsizes), (Hfull eq_refl). reflexivity.
    + rewrite tree_size_sumsz by (apply valid_sizes_update_size_tree; exact Hsizes).
      rewrite (sumsz_update _ seq oid qty Hbst Hat).
      rewrite Hvol, (tree_size_sumsz _ Hsizes). reflexivity.
Qed.

Lemma level_submit_refines : forall (o : option tree_level) oid sz,
  (forall l, o = Some l ->
     TreeLevelOK l /\ SQ.OrderMap.find oid (id_to_seq (tl_queue l)) = None) ->
  0 <= sz ->
  abs_level (tree_submit_level o oid sz) =
    match option_map abs_level o with
    | Some l => {| total_volume := total_volume l + sz;
                   queue_rev := MarketBook.enqueue oid (total_volume l) sz (queue_rev l) |}
    | None => {| total_volume := sz;
                 queue_rev := MarketBook.enqueue oid 0 sz MarketBook.empty_queue |}
    end /\
  TreeLevelOK (tree_submit_level o oid sz).
Proof.
  intros o oid sz Hold Hsz. destruct o as [l|]; cbn [tree_submit_level option_map].
  - destruct (Hold l eq_refl) as [[Hvq Hvol] Hfresh]. split.
    + unfold abs_level. cbn [tl_volume tl_queue total_volume queue_rev].
      rewrite tree_enqueue_equiv by exact Hvq. rewrite Hvol. reflexivity.
    + split; cbn [tl_volume tl_queue].
      * apply enqueue_valid; assumption.
      * destruct Hvq as [_ [Hsizes [Hlt _]]].
        unfold SQ.enqueue. cbn [q_tree].
        rewrite insert_tree_size by assumption. lia.
  - split; [reflexivity|].
    split; cbn [tl_volume tl_queue].
    + apply enqueue_valid; [apply empty_queue_valid | exact Hsz | apply F.empty_o].
    + simpl. lia.
Qed.

(* An order id present in a level's tree is in the orders map, with the node's size. *)
Lemma level_member_in_orders : forall om l p oid seq,
  TreeLevelOK l -> ValidLevel om (abs_level l) p ->
  SQ.OrderMap.find oid (id_to_seq (tl_queue l)) = Some seq ->
  exists ord s, OM.find oid om = Some ord /\
                tree_sz_at (q_tree (tl_queue l)) seq = Some s /\ size ord = s.
Proof.
  intros om l p oid seq Hok Hvl Hfind.
  pose proof (level_linked om l p Hok Hvl) as Hlink.
  destruct Hok as [[Hbst [_ [_ Hmap]]] _].
  assert (Hat : tree_oid_at (q_tree (tl_queue l)) seq oid = true) by (apply Hmap; exact Hfind).
  destruct (flat_decompose _ seq oid Hbst Hat) as [A [s [B [Hf [_ [_ Hsz]]]]]].
  destruct (Hlink seq oid s) as [ord [Hfo Hs]].
  { rewrite Hf. apply in_or_app. right. left. reflexivity. }
  exists ord, s. repeat split; assumption.
Qed.

(* ======================================================== *)
(* Price maps                                                *)
(* ======================================================== *)

Definition LevelsOK (m : PM.t tree_level) : Prop :=
  forall p l, PM.find p m = Some l -> TreeLevelOK l.

Lemma LevelsOK_add : forall m p l, LevelsOK m -> TreeLevelOK l -> LevelsOK (PM.add p l m).
Proof.
  intros m p l Hm Hl q l' Hf. rewrite PF.add_o in Hf.
  destruct (PM.E.eq_dec p q); [inversion Hf; subst; exact Hl | exact (Hm _ _ Hf)].
Qed.

Lemma LevelsOK_remove : forall m p, LevelsOK m -> LevelsOK (PM.remove p m).
Proof.
  intros m p Hm q l' Hf. rewrite PF.remove_o in Hf.
  destruct (PM.E.eq_dec p q); [discriminate | exact (Hm _ _ Hf)].
Qed.

Lemma map_add_equal : forall (A B : Type) (f : A -> B) p l m,
  PM.Equal (PM.map f (PM.add p l m)) (PM.add p (f l) (PM.map f m)).
Proof.
  intros A B f p l m k. rewrite PF.map_o, !PF.add_o, PF.map_o.
  destruct (PM.E.eq_dec p k); reflexivity.
Qed.

Lemma map_remove_equal : forall (A B : Type) (f : A -> B) p m,
  PM.Equal (PM.map f (PM.remove p m)) (PM.remove p (PM.map f m)).
Proof.
  intros A B f p m k. rewrite PF.map_o, !PF.remove_o, PF.map_o.
  destruct (PM.E.eq_dec p k); reflexivity.
Qed.

(* ======================================================== *)
(* Book                                                      *)
(* ======================================================== *)

Definition abs_book (tb : tree_book) : MarketBook.t :=
  {| orders := tb_orders tb;
     bids := PM.map abs_level (tb_bids tb);
     asks := PM.map abs_level (tb_asks tb) |}.

Definition ValidTreeBook (tb : tree_book) : Prop :=
  ValidBook (abs_book tb) /\ LevelsOK (tb_bids tb) /\ LevelsOK (tb_asks tb).

(* Books with the same orders and the same level at every price. *)
Definition book_equiv (b1 b2 : MarketBook.t) : Prop :=
  orders b1 = orders b2 /\ PM.Equal (bids b1) (bids b2) /\ PM.Equal (asks b1) (asks b2).

Lemma book_equiv_refl : forall b, book_equiv b b.
Proof. intros b. split; [reflexivity|]. split; intro k; reflexivity. Qed.

Lemma ValidBook_equiv : forall b1 b2, book_equiv b1 b2 -> ValidBook b2 -> ValidBook b1.
Proof.
  intros b1 b2 [Ho [Hb Ha]] [Vb Va]. split; intros p l Hf; rewrite Ho.
  - apply Vb. rewrite <- (Hb p). exact Hf.
  - apply Va. rewrite <- (Ha p). exact Hf.
Qed.

Lemma tree_empty_valid : ValidTreeBook tree_empty.
Proof.
  split; [|split].
  - split; intros p l Hf; cbn [abs_book tree_empty bids asks tb_bids tb_asks] in Hf;
      rewrite PF.map_o, PF.empty_o in Hf; discriminate.
  - intros p l Hf. cbn [tree_empty tb_bids] in Hf. rewrite PF.empty_o in Hf. discriminate.
  - intros p l Hf. cbn [tree_empty tb_asks] in Hf. rewrite PF.empty_o in Hf. discriminate.
Qed.

Definition tree_side_map (tb : tree_book) (s : side) : PM.t tree_level :=
  match s with Sell => tb_asks tb | Buy => tb_bids tb end.

Lemma abs_side_map : forall tb s,
  side_map (abs_book tb) s = PM.map abs_level (tree_side_map tb s).
Proof. intros tb []; reflexivity. Qed.

Lemma tree_level_valid : forall tb s p l,
  ValidTreeBook tb -> PM.find p (tree_side_map tb s) = Some l ->
  TreeLevelOK l /\ ValidLevel (tb_orders tb) (abs_level l) p.
Proof.
  intros tb s p l [[Vb Va] [Hb Ha]] Hf. destruct s; cbn [tree_side_map] in Hf.
  - split; [exact (Hb _ _ Hf)|]. apply (Vb p). cbn [abs_book bids].
    rewrite PF.map_o, Hf. reflexivity.
  - split; [exact (Ha _ _ Hf)|]. apply (Va p). cbn [abs_book asks].
    rewrite PF.map_o, Hf. reflexivity.
Qed.

(* ---------- Submit ---------- *)

Lemma tree_process_initial_order_refines : forall tb msg,
  ValidTreeBook tb ->
  0 <= size (order_val msg) ->
  OM.find (id (order_val msg)) (tb_orders tb) = None ->
  let tb' := tree_process_initial_order tb msg in
  book_equiv (abs_book tb') (MarketBook.process_initial_order (abs_book tb) msg) /\
  LevelsOK (tb_bids tb') /\ LevelsOK (tb_asks tb').
Proof.
  intros tb msg Hv Hsz Hfresh.
  assert (Hlvl : forall s l, PM.find (price (order_val msg)) (tree_side_map tb s) = Some l ->
            TreeLevelOK l /\ SQ.OrderMap.find (id (order_val msg)) (id_to_seq (tl_queue l)) = None).
  { intros s l Hf. destruct (tree_level_valid tb s _ l Hv Hf) as [Hok Hvl]. split; [exact Hok|].
    destruct (SQ.OrderMap.find (id (order_val msg)) (id_to_seq (tl_queue l))) as [seq|] eqn:E; [|reflexivity].
    destruct (level_member_in_orders _ l _ _ seq Hok Hvl E) as [ord [s0 [Hfo _]]].
    rewrite Hfresh in Hfo. discriminate. }
  destruct Hv as [_ [Hb Ha]].
  unfold tree_process_initial_order, MarketBook.process_initial_order.
  destruct (direction msg) eqn:Hdir; cbv beta iota zeta.
  - destruct (level_submit_refines (PM.find (price (order_val msg)) (tb_bids tb))
                (id (order_val msg)) (size (order_val msg)) (Hlvl Buy) Hsz) as [Habs Hok].
    split; [|split].
    + split; [reflexivity|]. split; [|intro k; reflexivity].
      cbn [abs_book bids tb_bids]. intro k.
      rewrite map_add_equal, !PF.add_o. destruct (PM.E.eq_dec (price (order_val msg)) k); [|reflexivity].
      rewrite Habs, PF.map_o. reflexivity.
    + cbn [tb_bids]. apply LevelsOK_add; assumption.
    + exact Ha.
  - destruct (level_submit_refines (PM.find (price (order_val msg)) (tb_asks tb))
                (id (order_val msg)) (size (order_val msg)) (Hlvl Sell) Hsz) as [Habs Hok].
    split; [|split].
    + split; [reflexivity|]. split; [intro k; reflexivity|].
      cbn [abs_book asks tb_asks]. intro k.
      rewrite map_add_equal, !PF.add_o. destruct (PM.E.eq_dec (price (order_val msg)) k); [|reflexivity].
      rewrite Habs, PF.map_o. reflexivity.
    + exact Hb.
    + cbn [tb_asks]. apply LevelsOK_add; assumption.
Qed.

(* ---------- Reductions ---------- *)

Definition list_update_side (oid qty : Z) (full : bool) (level_price : Z)
                            (map : PM.t price_level) : (PM.t price_level * Z * Z) :=
  match PM.find level_price map with
  | None => (map, 0, 0)
  | Some old_level =>
      let '(new_level, delta, start_pos) := MarketBook.apply_queue_reduction oid qty old_level full in
      (if (Z.gtb new_level.(total_volume) 0) || negb (MarketBook.queue_is_empty new_level.(queue_rev))
       then PM.add level_price new_level map
       else PM.remove level_price map,
       delta, start_pos)
  end.

Lemma update_side_refines : forall oid qty full pr m,
  LevelsOK m ->
  (forall l, PM.find pr m = Some l ->
     exists seq s, SQ.OrderMap.find oid (id_to_seq (tl_queue l)) = Some seq /\
                   tree_sz_at (q_tree (tl_queue l)) seq = Some s /\
                   (full = true -> qty = s)) ->
  forall m' d sp, tree_update_side oid qty full pr m = (m', d, sp) ->
  exists lm, list_update_side oid qty full pr (PM.map abs_level m) = (lm, d, sp) /\
             PM.Equal (PM.map abs_level m') lm /\ LevelsOK m'.
Proof.
  intros oid qty full pr m Hok Hh m' d sp Hu.
  unfold tree_update_side in Hu. unfold list_update_side. rewrite PF.map_o.
  destruct (PM.find pr m) as [l|] eqn:Hf; cbn [option_map].
  - destruct (Hh l eq_refl) as [seq [s [H1 [H2 H3]]]].
    destruct (tree_apply_queue_reduction oid qty l full) as [[nl d0] sp0] eqn:Hr.
    destruct (level_reduction_refines l oid qty full seq s (Hok _ _ Hf) H1 H2 H3 nl d0 sp0 Hr) as [Hl Hok'].
    rewrite Hl. cbn [abs_level total_volume queue_rev]. rewrite is_empty_refines.
    inversion Hu; subst m' d sp. clear Hu.
    destruct ((tl_volume nl >? 0) || negb (SQ.is_empty (tl_queue nl))).
    + eexists. split; [reflexivity|]. split; [apply map_add_equal | apply LevelsOK_add; assumption].
    + eexists. split; [reflexivity|]. split; [apply map_remove_equal | apply LevelsOK_remove; assumption].
  - inversion Hu; subst m' d sp. eexists. split; [reflexivity|].
    split; [intro k; reflexivity | exact Hok].
Qed.

Lemma tree_target_abs : forall tb msg,
  tree_get_target_order_details tb msg = MarketBook.get_target_order_details (abs_book tb) msg.
Proof. reflexivity. Qed.

Lemma reduce_liquidity_resolved : forall b msg oid qty full ord,
  event_type_val msg <> ExecuteHidden ->
  MarketBook.get_target_order_details b msg = (Some oid, qty, full) ->
  OM.find oid (orders b) = Some ord ->
  MarketBook.reduce_liquidity b msg =
    let new_orders :=
      if full then OM.remove oid (orders b)
      else OM.add oid {| id := oid; size := size ord - qty; price := price ord |} (orders b) in
    match direction msg with
    | Sell =>
        let '(new_asks, delta, sp) := list_update_side oid qty full (price ord) (asks b) in
        ({| orders := new_orders; bids := bids b; asks := new_asks |},
         {| delta_side := Sell; delta_price := price ord; delta_val := delta; start_queue_position := sp |})
    | Buy =>
        let '(new_bids, delta, sp) := list_update_side oid qty full (price ord) (bids b) in
        ({| orders := new_orders; bids := new_bids; asks := asks b |},
         {| delta_side := Buy; delta_price := price ord; delta_val := delta; start_queue_position := sp |})
    end.
Proof.
  intros b msg oid qty full ord HnH Ht Hfo.
  unfold MarketBook.reduce_liquidity.
  destruct (event_type_val msg); try congruence;
    rewrite Ht; cbv beta iota zeta; rewrite Hfo; reflexivity.
Qed.

Lemma tree_reduce_liquidity_resolved : forall tb msg oid qty full ord,
  event_type_val msg <> ExecuteHidden ->
  tree_get_target_order_details tb msg = (Some oid, qty, full) ->
  OM.find oid (tb_orders tb) = Some ord ->
  tree_reduce_liquidity tb msg =
    let new_orders :=
      if full then OM.remove oid (tb_orders tb)
      else OM.add oid {| id := oid; size := size ord - qty; price := price ord |} (tb_orders tb) in
    match direction msg with
    | Sell =>
        let '(new_asks, delta, sp) := tree_update_side oid qty full (price ord) (tb_asks tb) in
        ({| tb_orders := new_orders; tb_bids := tb_bids tb; tb_asks := new_asks |},
         {| delta_side := Sell; delta_price := price ord; delta_val := delta; start_queue_position := sp |})
    | Buy =>
        let '(new_bids, delta, sp) := tree_update_side oid qty full (price ord) (tb_bids tb) in
        ({| tb_orders := new_orders; tb_bids := new_bids; tb_asks := tb_asks tb |},
         {| delta_side := Buy; delta_price := price ord; delta_val := delta; start_queue_position := sp |})
    end.
Proof.
  intros tb msg oid qty full ord HnH Ht Hfo.
  unfold tree_reduce_liquidity.
  destruct (event_type_val msg); try congruence;
    rewrite Ht; cbv beta iota zeta; rewrite Hfo; reflexivity.
Qed.

(* What ValidMessage says about a reduction: the target resolves, is in the orders map,
   and rests in the level at its price on the message side. *)
Lemma valid_message_target : forall b msg,
  ValidActiveMessage b msg ->
  event_type_val msg <> Submit -> event_type_val msg <> ExecuteHidden ->
  exists oid qty full ord lvl,
    MarketBook.get_target_order_details b msg = (Some oid, qty, full) /\
    OM.find oid (orders b) = Some ord /\
    PM.find (price ord) (side_map b (direction msg)) = Some lvl /\
    In oid (map fst (rev (queue_rev lvl))).
Proof.
  intros b msg [_ Hm] HnS HnH.
  destruct (MarketBook.get_target_order_details b msg) as [[[oid|] qty] full] eqn:Ht.
  - destruct (event_type_val msg); try congruence;
      destruct Hm as [ord [Hfo [_ Hside]]]; exists oid, qty, full, ord;
      destruct (direction msg); destruct Hside as [lvl [Hfl [Hin _]]]; exists lvl;
      repeat split; assumption.
  - destruct (event_type_val msg); try congruence; contradiction.
Qed.

Lemma target_full_qty : forall b msg oid qty ord,
  MarketBook.get_target_order_details b msg = (Some oid, qty, true) ->
  OM.find oid (orders b) = Some ord ->
  qty = size ord.
Proof.
  intros b msg oid qty ord Ht Hfo. unfold MarketBook.get_target_order_details in Ht.
  destruct (OM.find (id (order_val msg)) (orders b)) as [t1|] eqn:H1.
  - injection Ht as Hoid Hqty Hfull. subst oid. rewrite H1 in Hfo. injection Hfo as <-.
    rewrite Hfull in Hqty. symmetry. exact Hqty.
  - destruct (OM.find (- price (order_val msg)) (orders b)) as [t2|] eqn:H2; [|discriminate].
    injection Ht as Hoid Hqty Hfull. subst oid. rewrite H2 in Hfo. injection Hfo as <-.
    rewrite Hfull in Hqty. symmetry. exact Hqty.
Qed.

Lemma tree_reduce_liquidity_refines : forall tb msg,
  ValidTreeBook tb ->
  ValidActiveMessage (abs_book tb) msg ->
  event_type_val msg <> Submit ->
  book_equiv (abs_book (fst (tree_reduce_liquidity tb msg)))
             (fst (MarketBook.reduce_liquidity (abs_book tb) msg)) /\
  snd (tree_reduce_liquidity tb msg) = snd (MarketBook.reduce_liquidity (abs_book tb) msg) /\
  LevelsOK (tb_bids (fst (tree_reduce_liquidity tb msg))) /\
  LevelsOK (tb_asks (fst (tree_reduce_liquidity tb msg))).
Proof.
  intros tb msg Hv Hm HnS.
  assert (Hcases : event_type_val msg = ExecuteHidden \/ event_type_val msg <> ExecuteHidden)
    by (destruct (event_type_val msg); (left; reflexivity) || (right; discriminate)).
  destruct Hcases as [Hh | HnH].
  - unfold tree_reduce_liquidity, MarketBook.reduce_liquidity. rewrite Hh. cbn [fst snd].
    destruct Hv as [_ [Hb Ha]]. split; [apply book_equiv_refl|]. split; [reflexivity|]. split; assumption.
  - destruct (valid_message_target _ _ Hm HnS HnH) as (oid & qty & full & ord & lvl & Ht & Hfo & Hfl & Hin).
    rewrite abs_side_map, PF.map_o in Hfl.
    destruct (PM.find (price ord) (tree_side_map tb (direction msg))) as [l|] eqn:Hft; [|discriminate].
    cbn [option_map] in Hfl. injection Hfl as <-.
    destruct (tree_level_valid tb _ _ l Hv Hft) as [Hok Hvl].
    assert (Hside : forall l0, PM.find (price ord) (tree_side_map tb (direction msg)) = Some l0 ->
              exists seq s, SQ.OrderMap.find oid (id_to_seq (tl_queue l0)) = Some seq /\
                            tree_sz_at (q_tree (tl_queue l0)) seq = Some s /\
                            (full = true -> qty = s)).
    { intros l0 Hl0. rewrite Hft in Hl0. injection Hl0 as <-.
      destruct (SQ.OrderMap.find oid (id_to_seq (tl_queue l))) as [seq|] eqn:E.
      - destruct (level_member_in_orders _ l _ _ seq Hok Hvl E) as [ord' [s [Hfo' [Hsz Hs]]]].
        cbn [abs_book orders] in Hfo. rewrite Hfo in Hfo'. injection Hfo' as <-.
        exists seq, s. repeat split; try assumption.
        intro Hfull. subst full. rewrite <- Hs. exact (target_full_qty _ _ _ _ _ Ht Hfo).
      - exfalso. cbn [abs_level queue_rev] in Hin. apply in_map_iff in Hin.
        destruct Hin as [[o p] [Ho Hin]]. cbn [fst] in Ho. subst o. apply in_rev in Hin.
        exact (oid_not_in_id_to_seq_not_in_list _ oid (proj1 Hok) E p Hin). }
    rewrite (reduce_liquidity_resolved _ _ _ _ _ _ HnH Ht Hfo).
    rewrite (tree_reduce_liquidity_resolved tb msg oid qty full ord HnH Ht Hfo).
    destruct Hv as [_ [Hb Ha]]. cbv zeta.
    destruct (direction msg); cbn [tree_side_map] in Hside.
    + destruct (tree_update_side oid qty full (price ord) (tb_bids tb)) as [[m' d] sp] eqn:Hu.
      destruct (update_side_refines oid qty full (price ord) (tb_bids tb) Hb Hside m' d sp Hu) as [lm [Hlu [Heq Hok']]].
      change (bids (abs_book tb)) with (PM.map abs_level (tb_bids tb)). rewrite Hlu.
      cbn [fst snd]. split; [|split; [reflexivity|split; assumption]].
      split; [reflexivity|]. split; [exact Heq | intro k; reflexivity].
    + destruct (tree_update_side oid qty full (price ord) (tb_asks tb)) as [[m' d] sp] eqn:Hu.
      destruct (update_side_refines oid qty full (price ord) (tb_asks tb) Ha Hside m' d sp Hu) as [lm [Hlu [Heq Hok']]].
      change (asks (abs_book tb)) with (PM.map abs_level (tb_asks tb)). rewrite Hlu.
      cbn [fst snd]. split; [|split; [reflexivity|split; assumption]].
      split; [reflexivity|]. split; [intro k; reflexivity | exact Heq].
Qed.

(* ======================================================== *)
(* One step of the engine                                    *)
(* ======================================================== *)

Lemma tree_step : forall tb msg,
  ValidTreeBook tb ->
  ValidMessage (abs_book tb) msg ->
  book_equiv (abs_book (fst (tree_process_message tb msg)))
             (fst (MarketBook.process_message (abs_book tb) msg)) /\
  snd (tree_process_message tb msg) = snd (MarketBook.process_message (abs_book tb) msg) /\
  LevelsOK (tb_bids (fst (tree_process_message tb msg))) /\
  LevelsOK (tb_asks (fst (tree_process_message tb msg))).
Proof.
  intros tb msg Hv Hm.
  unfold tree_process_message, MarketBook.process_message.
  destruct (event_type_val msg) eqn:He.
  all: try (apply tree_reduce_liquidity_refines;
            [exact Hv | apply valid_message_active; [exact Hm | rewrite He; discriminate ..] | rewrite He; discriminate]).
  2: { unfold ValidMessage in Hm. rewrite He in Hm.
       destruct Hm as [Hsz Hfresh]. rewrite He in Hfresh. cbn [fst snd].
       destruct (tree_process_initial_order_refines tb msg Hv Hsz Hfresh) as [H1 [H2 H3]].
       split; [exact H1|]. split; [reflexivity|]. split; assumption. }
  all: cbn [fst snd]; destruct Hv as [_ [Hb Ha]];
    (split; [apply book_equiv_refl|]); (split; [reflexivity|]); split; assumption.
Qed.

(* The tree engine's step, abstracted, is the list engine's step on the abstracted book. *)
Theorem tree_process_message_refines : forall tb msg,
  ValidTreeBook tb ->
  ValidMessage (abs_book tb) msg ->
  book_equiv (abs_book (fst (tree_process_message tb msg)))
             (fst (MarketBook.process_message (abs_book tb) msg)) /\
  snd (tree_process_message tb msg) = snd (MarketBook.process_message (abs_book tb) msg).
Proof.
  intros tb msg Hv Hm. destruct (tree_step tb msg Hv Hm) as [H1 [H2 _]]. split; assumption.
Qed.

Theorem tree_process_message_valid : forall tb msg,
  ValidTreeBook tb ->
  ValidMessage (abs_book tb) msg ->
  ValidTreeBook (fst (tree_process_message tb msg)).
Proof.
  intros tb msg Hv Hm. destruct (tree_step tb msg Hv Hm) as [Heq [_ [Hb Ha]]].
  split; [|split; assumption].
  apply (ValidBook_equiv _ _ Heq).
  pose proof (process_message_valid (abs_book tb) msg (proj1 Hv) Hm) as H.
  destruct (MarketBook.process_message (abs_book tb) msg). exact H.
Qed.

(* Queue-position delta soundness, transferred to the tree engine. *)
Theorem tree_process_message_delta_sound : forall tb msg oid qty full,
  ValidTreeBook tb ->
  ValidMessage (abs_book tb) msg ->
  (event_type_val msg = Cancel \/ event_type_val msg = Delete \/ event_type_val msg = ExecuteVisible) ->
  tree_get_target_order_details tb msg = (Some oid, qty, full) ->
  let delta := snd (tree_process_message tb msg) in
  exists ord lvl,
    OM.find oid (tb_orders tb) = Some ord /\
    PM.find (price ord) (side_map (abs_book tb) (direction msg)) = Some lvl /\
    In (oid, start_queue_position delta) (rev (queue_rev lvl)) /\
    delta_val delta = (- qty)%Z /\
    delta_price delta = price ord /\
    delta_side delta = direction msg.
Proof.
  intros tb msg oid qty full Hv Hm He Ht. cbv zeta.
  rewrite (proj2 (tree_process_message_refines tb msg Hv Hm)).
  exact (process_message_reduction_delta_sound (abs_book tb) msg oid qty full (proj1 Hv) Hm He Ht).
Qed.

(* ======================================================== *)
(* Message traces                                            *)
(* ======================================================== *)

Fixpoint tree_run (tb : tree_book) (msgs : list message) : tree_book :=
  match msgs with
  | [] => tb
  | m :: ms => tree_run (fst (tree_process_message tb m)) ms
  end.

(* Every message is valid for the book it is applied to. *)
Fixpoint ValidTrace (tb : tree_book) (msgs : list message) : Prop :=
  match msgs with
  | [] => True
  | m :: ms => ValidMessage (abs_book tb) m /\ ValidTrace (fst (tree_process_message tb m)) ms
  end.

Theorem tree_run_valid : forall msgs tb,
  ValidTreeBook tb -> ValidTrace tb msgs -> ValidTreeBook (tree_run tb msgs).
Proof.
  induction msgs as [|m ms IH]; intros tb Hv Ht; [exact Hv|].
  destruct Ht as [Hm Ht]. cbn [tree_run]. apply IH; [|exact Ht].
  apply tree_process_message_valid; assumption.
Qed.

Corollary tree_run_from_empty_valid : forall msgs,
  ValidTrace tree_empty msgs -> ValidTreeBook (tree_run tree_empty msgs).
Proof. intros msgs Ht. apply tree_run_valid; [apply tree_empty_valid | exact Ht]. Qed.

(* ======================================================== *)
(* Read-side functions                                       *)
(* ======================================================== *)

Theorem tree_get_next_queue_position_refines : forall tb p d,
  tree_get_next_queue_position tb p d = MarketBook.get_next_queue_position (abs_book tb) p d.
Proof.
  intros tb p d. unfold tree_get_next_queue_position, MarketBook.get_next_queue_position.
  destruct d; cbn [abs_book asks bids]; rewrite PF.map_o;
    match goal with |- context[PM.find p ?m] => destruct (PM.find p m) end; reflexivity.
Qed.

Definition abs_binding (kv : Z * tree_level) : Z * price_level := (fst kv, abs_level (snd kv)).

Lemma raw_elements_aux_map : forall (s : PM.Raw.tree tree_level) acc,
  PM.Raw.elements_aux (map abs_binding acc) (PM.Raw.map abs_level s) =
  map abs_binding (PM.Raw.elements_aux acc s).
Proof.
  induction s as [|l IHl k v r IHr h]; intros acc; simpl; [reflexivity|].
  rewrite IHr. exact (IHl ((k, v) :: PM.Raw.elements_aux acc r)).
Qed.

Lemma elements_map : forall m : PM.t tree_level,
  PM.elements (PM.map abs_level m) = map abs_binding (PM.elements m).
Proof.
  intros m. unfold PM.elements, PM.map, PM.Raw.elements. simpl.
  exact (raw_elements_aux_map (PM.this m) []).
Qed.

Lemma take_n_map : forall (A B : Type) (f : A -> B) n l,
  MarketBook.take_n n (map f l) = map f (MarketBook.take_n n l).
Proof.
  induction n as [|n IH]; intros l; [reflexivity|].
  destruct l as [|x l]; [reflexivity|]. simpl. rewrite IH. reflexivity.
Qed.

Lemma combine_levels_map : forall fuel a b acc,
  MarketBook.combine_levels fuel (map abs_binding a) (map abs_binding b) acc =
  tree_combine_levels fuel a b acc.
Proof.
  induction fuel as [|f IH]; intros a b acc; [reflexivity|].
  destruct a as [|[ap al] a], b as [|[bp bl] b]; simpl; try reflexivity.
  - exact (IH [] b _).
  - exact (IH a [] _).
  - exact (IH a b _).
Qed.

Theorem tree_get_top_n_levels_refines : forall tb n,
  tree_get_top_n_levels tb n = MarketBook.get_top_n_levels (abs_book tb) n.
Proof.
  intros tb n. unfold tree_get_top_n_levels, MarketBook.get_top_n_levels.
  cbn [abs_book asks bids]. rewrite !elements_map, <- map_rev, !take_n_map.
  symmetry. apply combine_levels_map.
Qed.

(* ======================================================== *)
(* Whole runs: the tree engine against the list engine       *)
(* ======================================================== *)

Lemma book_equiv_trans : forall b1 b2 b3, book_equiv b1 b2 -> book_equiv b2 b3 -> book_equiv b1 b3.
Proof.
  intros b1 b2 b3 [Ho [Hb Ha]] [Ho' [Hb' Ha']]. split; [congruence|].
  split; intro k; [rewrite (Hb k); apply Hb' | rewrite (Ha k); apply Ha'].
Qed.

Lemma add_equal : forall (A : Type) p (l : A) m1 m2,
  PM.Equal m1 m2 -> PM.Equal (PM.add p l m1) (PM.add p l m2).
Proof.
  intros A p l m1 m2 H k. rewrite !PF.add_o. destruct (PM.E.eq_dec p k); [reflexivity | apply H].
Qed.

Lemma remove_equal : forall (A : Type) p (m1 m2 : PM.t A),
  PM.Equal m1 m2 -> PM.Equal (PM.remove p m1) (PM.remove p m2).
Proof.
  intros A p m1 m2 H k. rewrite !PF.remove_o. destruct (PM.E.eq_dec p k); [reflexivity | apply H].
Qed.

Lemma list_update_side_equiv : forall oid qty full pr m1 m2 m1' d1 s1 m2' d2 s2,
  PM.Equal m1 m2 ->
  list_update_side oid qty full pr m1 = (m1', d1, s1) ->
  list_update_side oid qty full pr m2 = (m2', d2, s2) ->
  PM.Equal m1' m2' /\ d1 = d2 /\ s1 = s2.
Proof.
  intros oid qty full pr m1 m2 m1' d1 s1 m2' d2 s2 H H1 H2.
  unfold list_update_side in H1, H2. rewrite (H pr) in H1.
  destruct (PM.find pr m2) as [l|].
  - destruct (MarketBook.apply_queue_reduction oid qty l full) as [[nl d] sp].
    inversion H1; inversion H2; subst. split; [|split; reflexivity].
    destruct ((total_volume nl >? 0) || negb (MarketBook.queue_is_empty (queue_rev nl)));
      [apply add_equal | apply remove_equal]; exact H.
  - inversion H1; inversion H2; subst. split; [exact H | split; reflexivity].
Qed.

Lemma target_in_orders : forall b msg oid qty full,
  MarketBook.get_target_order_details b msg = (Some oid, qty, full) ->
  exists ord, OM.find oid (orders b) = Some ord.
Proof.
  intros b msg oid qty full Ht. unfold MarketBook.get_target_order_details in Ht.
  destruct (OM.find (id (order_val msg)) (orders b)) as [t1|] eqn:H1.
  - injection Ht as Hoid _ _. subst oid. exists t1. exact H1.
  - destruct (OM.find (- price (order_val msg)) (orders b)) as [t2|] eqn:H2; [|discriminate].
    injection Ht as Hoid _ _. subst oid. exists t2. exact H2.
Qed.

Lemma process_initial_order_equiv : forall b1 b2 msg,
  book_equiv b1 b2 ->
  book_equiv (MarketBook.process_initial_order b1 msg) (MarketBook.process_initial_order b2 msg).
Proof.
  intros b1 b2 msg [Ho [Hb Ha]]. unfold MarketBook.process_initial_order.
  rewrite Ho, (Hb (price (order_val msg))), (Ha (price (order_val msg))).
  destruct (direction msg); cbv beta iota zeta; (split; [reflexivity|]); cbn [bids asks];
    split; first [assumption | apply add_equal; assumption].
Qed.

(* The list engine cannot tell equivalent books apart. *)
Lemma reduce_liquidity_equiv : forall b1 b2 msg,
  book_equiv b1 b2 ->
  book_equiv (fst (MarketBook.reduce_liquidity b1 msg)) (fst (MarketBook.reduce_liquidity b2 msg)) /\
  snd (MarketBook.reduce_liquidity b1 msg) = snd (MarketBook.reduce_liquidity b2 msg).
Proof.
  intros b1 b2 msg Heq. pose proof Heq as [Ho [Hb Ha]].
  assert (Ht1 : MarketBook.get_target_order_details b1 msg = MarketBook.get_target_order_details b2 msg)
    by (unfold MarketBook.get_target_order_details; rewrite Ho; reflexivity).
  assert (Hcases : event_type_val msg = ExecuteHidden \/ event_type_val msg <> ExecuteHidden)
    by (destruct (event_type_val msg); (left; reflexivity) || (right; discriminate)).
  destruct Hcases as [Hh | HnH].
  { unfold MarketBook.reduce_liquidity. rewrite Hh. cbn [fst snd]. split; [exact Heq | reflexivity]. }
  destruct (MarketBook.get_target_order_details b2 msg) as [[[oid|] qty] full] eqn:Ht2.
  - destruct (target_in_orders _ _ _ _ _ Ht2) as [ord Hfo2].
    assert (Hfo1 : OM.find oid (orders b1) = Some ord) by (rewrite Ho; exact Hfo2).
    rewrite (reduce_liquidity_resolved b1 msg oid qty full ord HnH Ht1 Hfo1).
    rewrite (reduce_liquidity_resolved b2 msg oid qty full ord HnH Ht2 Hfo2).
    cbv zeta. rewrite Ho.
    destruct (direction msg).
    + destruct (list_update_side oid qty full (price ord) (bids b1)) as [[m1' d1] s1] eqn:E1.
      destruct (list_update_side oid qty full (price ord) (bids b2)) as [[m2' d2] s2] eqn:E2.
      destruct (list_update_side_equiv _ _ _ _ _ _ _ _ _ _ _ _ Hb E1 E2) as [Hm [Hd Hs]]. subst.
      cbn [fst snd]. split; [|reflexivity]. split; [reflexivity|]. split; assumption.
    + destruct (list_update_side oid qty full (price ord) (asks b1)) as [[m1' d1] s1] eqn:E1.
      destruct (list_update_side oid qty full (price ord) (asks b2)) as [[m2' d2] s2] eqn:E2.
      destruct (list_update_side_equiv _ _ _ _ _ _ _ _ _ _ _ _ Ha E1 E2) as [Hm [Hd Hs]]. subst.
      cbn [fst snd]. split; [|reflexivity]. split; [reflexivity|]. split; assumption.
  - unfold MarketBook.reduce_liquidity.
    destruct (event_type_val msg); try congruence;
      rewrite Ht1, Ht2; cbv beta iota zeta;
      (destruct (direction msg);
       [ rewrite (Hb (price (order_val msg)));
         destruct (PM.find (price (order_val msg)) (bids b2)) as [l|]
       | rewrite (Ha (price (order_val msg)));
         destruct (PM.find (price (order_val msg)) (asks b2)) as [l|] ]);
      repeat match goal with
             | |- context[if ?c then _ else _] => destruct c
             end;
      cbn [fst snd];
      (split; [|reflexivity]);
      first [ exact Heq
            | split; [exact Ho|]; cbn [bids asks];
              split; first [assumption | apply add_equal; assumption | apply remove_equal; assumption] ].
Qed.

Lemma process_message_equiv : forall b1 b2 msg,
  book_equiv b1 b2 ->
  book_equiv (fst (MarketBook.process_message b1 msg)) (fst (MarketBook.process_message b2 msg)) /\
  snd (MarketBook.process_message b1 msg) = snd (MarketBook.process_message b2 msg).
Proof.
  intros b1 b2 msg Heq. unfold MarketBook.process_message.
  destruct (event_type_val msg); try (apply reduce_liquidity_equiv; exact Heq);
    cbn [fst snd]; (split; [|reflexivity]);
    first [exact Heq | apply process_initial_order_equiv; exact Heq].
Qed.

Fixpoint list_run (b : MarketBook.t) (msgs : list message) : MarketBook.t :=
  match msgs with
  | [] => b
  | m :: ms => list_run (fst (MarketBook.process_message b m)) ms
  end.

Fixpoint tree_deltas (tb : tree_book) (msgs : list message) : list queue_position_delta :=
  match msgs with
  | [] => []
  | m :: ms => snd (tree_process_message tb m) :: tree_deltas (fst (tree_process_message tb m)) ms
  end.

Fixpoint list_deltas (b : MarketBook.t) (msgs : list message) : list queue_position_delta :=
  match msgs with
  | [] => []
  | m :: ms => snd (MarketBook.process_message b m) :: list_deltas (fst (MarketBook.process_message b m)) ms
  end.

(* Along a valid trace the tree engine and the list engine end in the same book
   and emit the same queue-position deltas. *)
Theorem tree_run_refines : forall msgs tb lb,
  ValidTreeBook tb -> ValidTrace tb msgs -> book_equiv (abs_book tb) lb ->
  book_equiv (abs_book (tree_run tb msgs)) (list_run lb msgs) /\
  tree_deltas tb msgs = list_deltas lb msgs.
Proof.
  induction msgs as [|m ms IH]; intros tb lb Hv Ht Heq.
  - split; [exact Heq | reflexivity].
  - destruct Ht as [Hm Ht]. cbn [tree_run list_run tree_deltas list_deltas].
    destruct (tree_process_message_refines tb m Hv Hm) as [Hstep Hdelta].
    destruct (process_message_equiv (abs_book tb) lb m Heq) as [Hstep' Hdelta'].
    destruct (IH (fst (tree_process_message tb m)) (fst (MarketBook.process_message lb m))
                (tree_process_message_valid tb m Hv Hm) Ht
                (book_equiv_trans _ _ _ Hstep Hstep')) as [Hb Hd].
    split; [exact Hb|]. rewrite Hd, Hdelta, Hdelta'. reflexivity.
Qed.

Lemma abs_empty : book_equiv (abs_book tree_empty) MarketBook.empty.
Proof.
  split; [reflexivity|].
  split; intro k; cbn [abs_book tree_empty MarketBook.empty bids asks tb_bids tb_asks];
    rewrite PF.map_o, !PF.empty_o; reflexivity.
Qed.

Corollary tree_run_from_empty_refines : forall msgs,
  ValidTrace tree_empty msgs ->
  book_equiv (abs_book (tree_run tree_empty msgs)) (list_run MarketBook.empty msgs) /\
  tree_deltas tree_empty msgs = list_deltas MarketBook.empty msgs.
Proof.
  intros msgs Ht. apply tree_run_refines; [apply tree_empty_valid | exact Ht | apply abs_empty].
Qed.
