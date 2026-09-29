From Coq Require Import ZArith List Lia.
Require Import proofs.Models.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.

Import ListNotations.

Lemma queue_rev_list_go_app : forall tr acc pos,
  queue_rev_list_go acc pos tr = 
  let '(res_list, res_pos) := queue_rev_list_go [] pos tr in
  (res_list ++ acc, res_pos).
Proof.
  induction tr; intros acc pos.
  - simpl. reflexivity.
  - simpl.
    rewrite IHtr1.
    destruct (queue_rev_list_go [] pos tr1) as [l_list l_pos] eqn:Hl.
    rewrite IHtr2.
    rewrite (IHtr2 ((oid, l_pos) :: l_list) (l_pos + sz)%Z).
    destruct (queue_rev_list_go [] (l_pos + sz)%Z tr2) as [r_list r_pos] eqn:Hr.
    f_equal.
    rewrite <- app_assoc.
    simpl.
    reflexivity.
Qed.

Fixpoint valid_sizes (t : tree) : Prop :=
  match t with
  | Leaf => True
  | Node _ _ _ sz sum_sz l r =>
      sum_sz = (sz + tree_size l + tree_size r)%Z /\
      valid_sizes l /\ valid_sizes r
  end.

Lemma queue_rev_list_go_pos : forall tr acc pos,
  valid_sizes tr ->
  snd (queue_rev_list_go acc pos tr) = (pos + tree_size tr)%Z.
Proof.
  induction tr; intros acc pos Hvalid.
  - simpl. lia.
  - simpl in Hvalid. destruct Hvalid as [Hsum [Hl Hr]].
    simpl.
    destruct (queue_rev_list_go acc pos tr1) as [l_list l_pos] eqn:Hl_eq.
    assert (H_l_pos : l_pos = (pos + tree_size tr1)%Z).
    { replace l_pos with (snd (queue_rev_list_go acc pos tr1)) by (rewrite Hl_eq; reflexivity).
      apply IHtr1; auto. }
    assert (H_r_pos : snd (queue_rev_list_go ((oid, l_pos) :: l_list) (l_pos + sz)%Z tr2) = ((l_pos + sz) + tree_size tr2)%Z).
    { apply IHtr2; auto. }
    rewrite H_r_pos. rewrite H_l_pos. lia.
Qed.

Lemma queue_rev_list_go_Node : forall h k oid sz sum_sz l r acc pos,
  valid_sizes (Node h k oid sz sum_sz l r) ->
  queue_rev_list_go acc pos (Node h k oid sz sum_sz l r) =
  (fst (queue_rev_list_go [] (pos + tree_size l + sz)%Z r) ++ [(oid, (pos + tree_size l)%Z)] ++ fst (queue_rev_list_go [] pos l) ++ acc, 
   (pos + tree_size l + sz + tree_size r)%Z).
Proof.
  intros h k oid sz sum_sz l r acc pos Hvalid.
  simpl in Hvalid. destruct Hvalid as [Hsum [Hl Hr]].
  simpl.
  destruct (queue_rev_list_go acc pos l) as [l_list l_pos] eqn:Hl_eq.
  assert (H_l_pos : l_pos = (pos + tree_size l)%Z).
  { replace l_pos with (snd (queue_rev_list_go acc pos l)) by (rewrite Hl_eq; reflexivity).
    rewrite queue_rev_list_go_pos; auto. }
  rewrite H_l_pos.
  rewrite queue_rev_list_go_app.
  destruct (queue_rev_list_go [] (pos + tree_size l + sz)%Z r) as [r_list r_pos] eqn:Hr_eq.
  f_equal.
  - replace l_list with (fst (queue_rev_list_go acc pos l)) by (rewrite Hl_eq; reflexivity).
    rewrite queue_rev_list_go_app.
    destruct (queue_rev_list_go [] pos l) as [l_list_base l_pos_base] eqn:Hl_base_eq.
    simpl. reflexivity.
  - replace r_pos with (snd (queue_rev_list_go [] (pos + tree_size l + sz)%Z r)) by (rewrite Hr_eq; reflexivity).
    rewrite queue_rev_list_go_pos; auto.
Qed.

Lemma queue_rev_list_make_node : forall l r k oid sz acc pos,
  valid_sizes l -> valid_sizes r ->
  queue_rev_list_go acc pos (make_node k oid sz l r) =
  (fst (queue_rev_list_go [] (pos + tree_size l + sz)%Z r) ++ [(oid, (pos + tree_size l)%Z)] ++ fst (queue_rev_list_go [] pos l) ++ acc, 
   (pos + tree_size l + sz + tree_size r)%Z).
Proof.
  intros l r k oid sz acc pos Hl Hr.
  unfold make_node.
  apply queue_rev_list_go_Node.
  simpl. repeat split; auto.
Qed.

Lemma valid_sizes_make_node : forall k oid sz l r,
  valid_sizes l -> valid_sizes r -> valid_sizes (make_node k oid sz l r).
Proof.
  intros k oid sz l r Hl Hr.
  unfold make_node. simpl. repeat split; auto.
Qed.

Ltac solve_list_eq :=
  cbn [fst];
  repeat rewrite <- app_assoc;
  repeat rewrite app_nil_r;
  repeat rewrite app_nil_l;
  repeat match goal with
  | |- (?A ++ ?B) = (?C ++ ?D) => f_equal
  | |- (?A, ?B) = (?C, ?D) => f_equal
  | |- (?A :: ?B) = (?C :: ?D) => f_equal
  | |- fst ?A = fst ?B => f_equal
  | |- queue_rev_list_go ?A ?B ?C = queue_rev_list_go ?D ?E ?F => f_equal
  | |- _ = _ => simpl; try lia; match goal with | |- ?G => idtac "STUCK ON:" G end; fail
  end.

Lemma balance_preserves_flattening : forall k oid sz l r acc pos,
  valid_sizes l -> valid_sizes r ->
  queue_rev_list_go acc pos (balance k oid sz l r) = queue_rev_list_go acc pos (make_node k oid sz l r).
Proof.
  intros k oid sz l r acc pos Hl Hr.
  unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [| hl kl oidl szl sum_szl ll lr].
    + reflexivity.
    + assert (Hl_copy := Hl). simpl in Hl_copy. destruct Hl_copy as [Hsum_l [Hll Hlr]].
      destruct (Z.geb (height ll) (height lr)).
      * repeat rewrite queue_rev_list_make_node by eauto using valid_sizes_make_node.
        f_equal.
        -- rewrite queue_rev_list_go_Node by apply Hl.
           rewrite Hsum_l. solve_list_eq.
        -- unfold make_node. try rewrite Hsum_l. try rewrite Hsum_lr. simpl. lia.
      * destruct lr as [| hlr klr oidlr szlr sum_szlr lrl lrr].
        ** reflexivity.
        ** assert (Hlr_copy := Hlr). simpl in Hlr_copy. destruct Hlr_copy as [Hsum_lr [Hlrl Hlrr]].
           repeat rewrite queue_rev_list_make_node by eauto using valid_sizes_make_node.
           f_equal.
           --- rewrite queue_rev_list_go_Node by apply Hl.
               rewrite queue_rev_list_go_Node by apply Hlr.
               try rewrite Hsum_l. try rewrite Hsum_lr. solve_list_eq.
           --- unfold make_node. try rewrite Hsum_l. try rewrite Hsum_lr. simpl. lia.
  - destruct (Z.gtb (height r) (height l + 2)).
    + destruct r as [| hr kr oidr szr sum_szr rl rr].
      * reflexivity.
      * assert (Hr_copy := Hr). simpl in Hr_copy. destruct Hr_copy as [Hsum_r [Hrl Hrr]].
        destruct (Z.geb (height rr) (height rl)).
        -- repeat rewrite queue_rev_list_make_node by eauto using valid_sizes_make_node.
           f_equal.
           ++ rewrite queue_rev_list_go_Node by apply Hr.
              try rewrite Hsum_r. solve_list_eq.
           ++ unfold make_node. try rewrite Hsum_r. try rewrite Hsum_rl. simpl. lia.
        -- destruct rl as [| hrl krl oidrl szrl sum_szrl rll rlr].
           ++ reflexivity.
           ++ assert (Hrl_copy := Hrl). simpl in Hrl_copy. destruct Hrl_copy as [Hsum_rl [Hrll Hrlr]].
              destruct (Z.geb (height rll) (height rlr)).
              --- repeat rewrite queue_rev_list_make_node by (eauto using valid_sizes_make_node).
                  f_equal.
                  +++ rewrite queue_rev_list_go_Node by apply Hr.
                      rewrite queue_rev_list_go_Node by apply Hrl.
                      try rewrite Hsum_r. try rewrite Hsum_rl. solve_list_eq.
                  +++ unfold make_node. try rewrite Hsum_r. try rewrite Hsum_rl. simpl. lia.
              --- repeat rewrite queue_rev_list_make_node by (eauto using valid_sizes_make_node).
                  f_equal.
                  +++ rewrite queue_rev_list_go_Node by apply Hr.
                      rewrite queue_rev_list_go_Node by apply Hrl.
                      try rewrite Hsum_r. try rewrite Hsum_rl. solve_list_eq.
                  +++ unfold make_node. try rewrite Hsum_r. try rewrite Hsum_rl. simpl. lia.
    + reflexivity.
Qed.

Inductive ForallTree (P : Z -> Z -> Z -> Prop) : tree -> Prop :=
  | ForallTree_Leaf : ForallTree P Leaf
  | ForallTree_Node : forall h k oid sz sum_sz l r,
      P k oid sz -> ForallTree P l -> ForallTree P r ->
      ForallTree P (Node h k oid sz sum_sz l r).

Lemma balance_valid_sizes : forall k oid sz l r,
  valid_sizes l -> valid_sizes r ->
  valid_sizes (balance k oid sz l r).
Proof.
  intros k oid sz l r Hl Hr.
  unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [| hl kl oidl szl sum_szl ll lr].
    + simpl. auto.
    + destruct (Z.geb (height ll) (height lr)).
      * repeat apply valid_sizes_make_node; simpl in Hl; tauto.
      * destruct lr as [| hlr klr oidlr szlr sum_szlr lrl lrr].
        ** simpl. auto.
        ** repeat apply valid_sizes_make_node; simpl in Hl; tauto.
  - destruct (Z.gtb (height r) (height l + 2)).
    + destruct r as [| hr kr oidr szr sum_szr rl rr].
      * simpl. auto.
      * destruct (Z.geb (height rr) (height rl)).
        -- repeat apply valid_sizes_make_node; simpl in Hr; tauto.
        -- destruct rl as [| hrl krl oidrl szrl sum_szrl rll rlr].
           ++ simpl. auto.
           ++ repeat apply valid_sizes_make_node; simpl in Hr; tauto.
    + apply valid_sizes_make_node; auto.
Qed.

Lemma insert_tree_valid_sizes : forall t key oid sz,
  valid_sizes t -> valid_sizes (insert_tree t key oid sz).
Proof.
  induction t as [| h k o s sum_sz l IHl r IHr]; intros key oid sz Hvalid.
  - simpl. unfold make_node. simpl. lia.
  - simpl in Hvalid. destruct Hvalid as [Hvalid_l [Hvalid_r Hsum]].
    simpl.
    destruct (Z.ltb key k) eqn:Elt.
    { apply balance_valid_sizes; auto. }
    destruct (Z.gtb key k) eqn:Egt.
    { apply balance_valid_sizes; auto. }
    { apply valid_sizes_make_node; auto. }
Qed.

Lemma balance_size : forall k o s l r,
  valid_sizes l -> valid_sizes r ->
  tree_size (balance k o s l r) = (s + tree_size l + tree_size r)%Z.
Proof.
  intros k o s l r Hl Hr.
  unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [| hl kl oidl szl sum_szl ll lr].
    + simpl in *. lia.
    + simpl in Hl. destruct Hl as [Hl_sum [Hl_l Hl_r]].
      destruct (Z.geb (height ll) (height lr)).
      * simpl in *. lia.
      * destruct lr as [| hlr klr oidlr szlr sum_szlr lrl lrr].
        ** simpl in *. lia.
        ** simpl in Hl_r. destruct Hl_r as [Hlr_sum [Hlr_l Hlr_r]].
           simpl in *. lia.
  - destruct (Z.gtb (height r) (height l + 2)).
    + destruct r as [| hr kr oidr szr sum_szr rl rr].
      * simpl in *. lia.
      * simpl in Hr. destruct Hr as [Hr_sum [Hr_l Hr_r]].
        destruct (Z.geb (height rr) (height rl)).
        -- simpl in *. lia.
        -- destruct rl as [| hrl krl oidrl szrl sum_szrl rll rlr].
           ++ simpl in *. lia.
           ++ simpl in Hr_l. destruct Hr_l as [Hrl_sum [Hrl_l Hrl_r]].
              simpl in *. lia.
    + simpl in *. lia.
Qed.

Lemma insert_tree_size : forall t key oid sz,
  valid_sizes t ->
  ForallTree (fun k _ _ => (k < key)%Z) t ->
  tree_size (insert_tree t key oid sz) = (tree_size t + sz)%Z.
Proof.
  induction t as [| h k o s sum_sz l IHl r IHr]; intros key oid sz Hvalid Hforall.
  - simpl. lia.
  - simpl in Hvalid. destruct Hvalid as [Hsum [Hl Hr]].
    inversion Hforall; subst.
    simpl.
    assert (Elt: (key <? k)%Z = false).
    { apply Z.ltb_ge. lia. }
    rewrite Elt.
    assert (Egt: (key >? k)%Z = true).
    { apply Z.gtb_gt. lia. }
    rewrite Egt.
    rewrite balance_size by (eauto using insert_tree_valid_sizes).
    rewrite IHr by auto. lia.
Qed.

Lemma insert_max_preserves_flattening : forall t key oid sz acc pos,
  ForallTree (fun k _ _ => (k < key)%Z) t ->
  valid_sizes t ->
  queue_rev_list_go acc pos (insert_tree t key oid sz) =
  queue_rev_list_go acc pos (make_node key oid sz t Leaf).
Proof.
  induction t as [| h k o s sum_sz l IHl r IHr]; intros key oid sz acc pos Hforall Hvalid.
  - simpl. reflexivity.
  - cbn [insert_tree]. inversion Hforall as [| ? ? ? ? ? ? ? Hk Hl Hr_forall]; subst.
    assert (Hvalid_copy := Hvalid).
    simpl in Hvalid_copy. destruct Hvalid_copy as [Hvalid_l [Hvalid_r Hsum]].
    assert (H_lt : (key > k)%Z) by lia.
    assert (Elt: (key <? k)%Z = false).
    { apply Z.ltb_ge. lia. }
    rewrite Elt.
    assert (Egt: (key >? k)%Z = true).
    { apply Z.gtb_gt. lia. }
    rewrite Egt.
    rewrite balance_preserves_flattening by (eauto using valid_sizes_make_node, insert_tree_valid_sizes).
    repeat rewrite queue_rev_list_make_node by (eauto using valid_sizes_make_node, insert_tree_valid_sizes).
    rewrite IHr by auto.
    assert (Hvalid_leaf : valid_sizes Leaf) by (simpl; auto).
    repeat rewrite queue_rev_list_make_node by (eauto using valid_sizes_make_node, insert_tree_valid_sizes).
    f_equal.
    + rewrite queue_rev_list_go_Node by apply Hvalid.
      cbn [fst]. repeat rewrite <- app_assoc. repeat rewrite app_nil_r. repeat rewrite app_nil_l.
      solve_list_eq.
    + unfold make_node. try rewrite Hsum. rewrite insert_tree_size by auto. simpl. lia.
Qed.

Fixpoint BST (t : tree) : Prop :=
  match t with
  | Leaf => True
  | Node _ k _ _ _ l r =>
      ForallTree (fun k' _ _ => (k' < k)%Z) l /\
      ForallTree (fun k' _ _ => (k' > k)%Z) r /\
      BST l /\ BST r
  end.

(* TreeOidAt: the node with key=seq in tree t has oid=oid *)
Fixpoint tree_oid_at (t : tree) (seq oid : Z) : bool :=
  match t with
  | Leaf => false
  | Node _ k node_oid _ _ l r =>
      if Z.eqb seq k then Z.eqb node_oid oid
      else if Z.ltb seq k then tree_oid_at l seq oid
      else tree_oid_at r seq oid
  end.

Definition ValidQueue (q : queue_t) : Prop :=
  BST q.(q_tree) /\
  valid_sizes q.(q_tree) /\
  ForallTree (fun k' _ _ => (k' < q.(next_seq))%Z) q.(q_tree) /\
  (* id_to_seq correctly reflects the tree: oid maps to seq iff tree has node(seq, oid) *)
  (forall oid seq,
    SizeAugmentedQueue.OrderMap.find oid q.(id_to_seq) = Some seq <->
    tree_oid_at q.(q_tree) seq oid = true).

Theorem tree_enqueue_equiv : forall (q : queue_t) (oid sz : Z),
  ValidQueue q ->
  queue_rev_list (SizeAugmentedQueue.enqueue oid sz q) = MarketBook.enqueue oid (tree_size q.(q_tree)) sz (queue_rev_list q).
Proof.
  intros q oid sz [Hbst [Hvalid [Hforall _]]].
  unfold SizeAugmentedQueue.enqueue, queue_rev_list, MarketBook.enqueue.
  simpl.
  rewrite insert_max_preserves_flattening by auto.
  rewrite queue_rev_list_make_node by (auto; simpl; auto).
  simpl. rewrite app_nil_r. reflexivity.
Qed.

(* ======================================================== *)
(* Helper lemmas for tree_cancel_equiv                       *)
(* ======================================================== *)

(* BST: all keys in left subtree are strictly less than root key *)
Lemma ForallTree_impl : forall t P Q,
  ForallTree P t ->
  (forall k' oid' sz', P k' oid' sz' -> Q k' oid' sz') ->
  ForallTree Q t.
Proof.
  induction t; intros P Q Hforall Himpl.
  - constructor.
  - inversion Hforall; subst.
    constructor; eauto.
Qed.

Lemma forall_tree_ne_from_gt : forall t k,
  ForallTree (fun k' _ _ => (k' > k)%Z) t ->
  ForallTree (fun k' _ _ => k' <> k) t.
Proof.
  induction t; intros k Hforall.
  - constructor.
  - inversion Hforall; subst.
    constructor; [lia | eauto | eauto].
Qed.

Lemma forall_tree_ne_from_lt : forall t k,
  ForallTree (fun k' _ _ => (k' < k)%Z) t ->
  ForallTree (fun k' _ _ => k' <> k) t.
Proof.
  induction t; intros k Hforall.
  - constructor.
  - inversion Hforall; subst.
    constructor; [lia | eauto | eauto].
Qed.

(* The traversal can be split at a target key that's in the BST *)
Lemma queue_rev_list_go_Node_split : forall h key oid sz sum_sz l r acc pos,
  valid_sizes (Node h key oid sz sum_sz l r) ->
  queue_rev_list_go acc pos (Node h key oid sz sum_sz l r) =
  (fst (queue_rev_list_go [] (pos + tree_size l + sz)%Z r) ++
   [(oid, (pos + tree_size l)%Z)] ++
   fst (queue_rev_list_go [] pos l) ++ acc,
   (pos + tree_size l + sz + tree_size r)%Z).
Proof.
  intros.
  simpl in H. destruct H as [Hsum [Hl Hr]].
  apply queue_rev_list_go_Node.
  simpl. repeat split; auto.
Qed.

(* First: what the BST gives us about found keys *)
Lemma bst_left_lt : forall h k oid sz sum_sz l r,
  BST (Node h k oid sz sum_sz l r) ->
  ForallTree (fun k' _ _ => (k' < k)%Z) l.
Proof.
  intros h k oid sz sum_sz l r H. simpl in H. tauto.
Qed.

Lemma bst_right_gt : forall h k oid sz sum_sz l r,
  BST (Node h k oid sz sum_sz l r) ->
  ForallTree (fun k' _ _ => (k' > k)%Z) r.
Proof.
  intros h k oid sz sum_sz l r H. simpl in H. tauto.
Qed.

(* BST of a node implies BST of both subtrees *)
(* Actually our BST is only one-level deep (not recursive) *)
(* But tree_oid_at t k = false when k is not in tree t at all, which is implied by ForallTree *)
Lemma tree_oid_at_key_not_present : forall t tgt_key target_oid,
  ForallTree (fun k' _ _ => k' <> tgt_key) t ->
  tree_oid_at t tgt_key target_oid = false.
Proof.
  induction t; intros tgt_key target_oid Hforall.
  - reflexivity.
  - inversion Hforall as [| ? ? ? ? ? ? ? Hk Hl Hr]; subst.
    simpl.
    destruct (Z.eqb tgt_key key) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst. exfalso. apply Hk. reflexivity.
    + destruct (Z.ltb tgt_key key).
      * apply IHt1. exact Hl.
      * apply IHt2. exact Hr.
Qed.

(* filter_and_shift where oid is not found: all elements are shifted by delta, result is reversed *)
Lemma filter_and_shift_not_found : forall lst oid remove_qty is_full acc delta start_pos,
  (forall p, ~ In (oid, p) lst) ->
  MarketBook.filter_and_shift oid remove_qty is_full lst acc delta start_pos =
  (rev (map (fun '(q_oid, q_pos) => (q_oid, (q_pos + delta)%Z)) lst) ++ acc, delta, start_pos).
Proof.
  induction lst; intros oid remove_qty is_full acc delta start_pos Hnot.
  - simpl. reflexivity.
  - destruct a as [q_oid q_pos].
    simpl.
    assert (Hne : Z.eqb q_oid oid = false).
    { apply Z.eqb_neq. intro Heq. subst.
      apply (Hnot q_pos). simpl. left. reflexivity. }
    rewrite Hne.
    rewrite IHlst.
    + simpl. rewrite <- app_assoc. simpl. reflexivity.
    + intros p Hin. apply (Hnot p). simpl. right. exact Hin.
Qed.

(* If tree_oid_at t seq oid = false for all seq, then oid doesn't appear in any traversal element *)
Lemma tree_oid_not_in_traversal : forall t target_oid pos,
  BST t ->
  (forall seq, tree_oid_at t seq target_oid = false) ->
  ~ In target_oid (map fst (fst (queue_rev_list_go [] pos t))).
Proof.
  induction t; intros target_oid pos Hbst Hnot Hin.
  - simpl in Hin. exact Hin.
  - (* Node h key oid sz sum_sz t1 t2 *)
    apply in_map_iff in Hin.
    destruct Hin as [[a b] [Hfst Hin_pair]].
    simpl in Hfst. subst.
    simpl in Hin_pair.
    destruct (queue_rev_list_go [] pos t1) as [l_list l_pos] eqn:Hl.
    simpl in Hin_pair.
    rewrite queue_rev_list_go_app in Hin_pair.
    destruct (queue_rev_list_go [] (l_pos + sz)%Z t2) as [r_list r_pos] eqn:Hr.
    simpl fst in Hin_pair.
    try rewrite app_nil_r in Hin_pair.
    rewrite in_app_iff in Hin_pair.
    pose proof (bst_left_lt _ _ _ _ _ _ _ Hbst) as Hbst_l.
    pose proof (bst_right_gt _ _ _ _ _ _ _ Hbst) as Hbst_r.
    (* BST_l: all keys in t1 < key; BST_r: all keys in t2 > key *)
    destruct Hin_pair as [Hin_r | Hin_l].
    + (* In right subtree result *)
      apply (IHt2 target_oid (l_pos + sz)%Z).
      * (* BST t2 from Hbst *)
        simpl in Hbst. tauto.
      * intros seq. specialize (Hnot seq). simpl in Hnot.
        destruct (Z.eqb seq key) eqn:Hek.
        -- (* seq = key: need tree_oid_at t2 key target_oid = false *)
           (* From Hbst_r: all keys in t2 > key, so key not in t2 *)
           apply Z.eqb_eq in Hek. subst.
           apply tree_oid_at_key_not_present.
           exact (forall_tree_ne_from_gt _ _ Hbst_r).
        -- destruct (Z.ltb seq key) eqn:Hlt.
           ++ (* seq < key, so Hnot gives tree_oid_at t1 seq, but we need t2 *)
              (* Since seq < key and t2 has keys > key > seq, all k' in t2 != seq *)
              apply tree_oid_at_key_not_present.
              apply ForallTree_impl with (P := fun k' _ _ => (k' > key)%Z).
              ** exact Hbst_r.
              ** intros k' _ _ Hgt. apply Z.ltb_lt in Hlt. lia.
           ++ exact Hnot.
      * apply in_map_iff. exists (target_oid, b). split; [reflexivity|].
        replace (fst (queue_rev_list_go [] (l_pos + sz)%Z t2)) with r_list by (rewrite Hr; reflexivity).
        exact Hin_r.
    + destruct Hin_l as [Hmid | Hin_l].
      * injection Hmid as Hoid_eq _.
        specialize (Hnot key). simpl in Hnot.
        rewrite Z.eqb_refl in Hnot.
        rewrite Hoid_eq in Hnot.
        rewrite Z.eqb_refl in Hnot. discriminate.
      * apply (IHt1 target_oid pos).
        -- (* BST t1 from Hbst *)
           simpl in Hbst. tauto.
        -- intros seq. specialize (Hnot seq). simpl in Hnot.
           destruct (Z.eqb seq key) eqn:Hek.
           ++ (* seq = key: need tree_oid_at t1 key = false *)
              apply Z.eqb_eq in Hek. subst.
              apply tree_oid_at_key_not_present.
              exact (forall_tree_ne_from_lt _ _ Hbst_l).
           ++ destruct (Z.ltb seq key) eqn:Hlt.
              ** exact Hnot.
              ** (* seq > key, Hnot gives tree_oid_at t2 seq, but we need t1 *)
                 apply tree_oid_at_key_not_present.
                 eapply ForallTree_impl with (P := fun k' _ _ => (k' < key)%Z).
                 --- exact Hbst_l.
                 --- intros k' _ _ Hlt'. apply Z.ltb_ge in Hlt. lia.
        -- apply in_map_iff. exists (target_oid, b). split; [reflexivity|].
           replace (fst (queue_rev_list_go [] pos t1)) with l_list by (rewrite Hl; reflexivity).
           exact Hin_l.
Qed.

(* Simpler: oid not in map → no element of traversal has it as first component *)
Lemma oid_not_in_id_to_seq_not_in_list : forall q oid,
  ValidQueue q ->
  SizeAugmentedQueue.OrderMap.find oid (id_to_seq q) = None ->
  forall p, ~ In (oid, p) (queue_rev_list q).
Proof.
  intros q oid [Hbst [_ [_ Hmap]]] Hnone p Hin.
  unfold queue_rev_list in Hin.
  assert (Hnot : forall seq, tree_oid_at (q_tree q) seq oid = false).
  { intros seq.
    destruct (tree_oid_at (q_tree q) seq oid) eqn:Heq; auto.
    apply Hmap in Heq. rewrite Hnone in Heq. discriminate. }
  pose proof (tree_oid_not_in_traversal (q_tree q) oid 0%Z Hbst Hnot) as Hnot_in.
  apply Hnot_in.
  apply in_map_iff. exists (oid, p). split; auto.
Qed.

(* The queue_rev_list of the empty queue *)
Lemma queue_rev_list_empty : queue_rev_list SizeAugmentedQueue.empty = [].
Proof. reflexivity. Qed.

Lemma rev_map_add_0 : forall (lst : list (Z * Z)),
  rev (map (fun '(q_oid, q_pos) => (q_oid, (q_pos + 0)%Z)) (rev lst)) ++ [] = lst.
Proof.
  intros lst. rewrite app_nil_r.
  rewrite map_rev. rewrite rev_involutive.
  rewrite <- (map_id lst) at 2. apply map_ext. intros [o p]. f_equal. lia.
Qed.

Lemma valid_sizes_update_size : forall t seq remove_qty,
  valid_sizes t ->
  valid_sizes (update_size_tree t seq remove_qty).
Proof.
  induction t; intros seq remove_qty H; [simpl; auto|].
  destruct H as [Hsum [Hl Hr]].
  simpl.
  destruct (Z.ltb seq key).
  - apply balance_valid_sizes; auto.
  - destruct (Z.gtb seq key).
    + apply balance_valid_sizes; auto.
    + apply valid_sizes_make_node; auto.
Qed.

Lemma valid_sizes_remove_min : forall t,
  valid_sizes t ->
  valid_sizes (remove_min t).
Proof.
  induction t; intros H; [simpl; auto|].
  destruct H as [Hsum [Hl Hr]].
  simpl.
  destruct t1.
  - exact Hr.
  - apply balance_valid_sizes; auto.
Qed.

Lemma valid_sizes_delete_tree : forall t seq,
  valid_sizes t ->
  valid_sizes (delete_tree t seq).
Proof.
  induction t; intros seq H; [simpl; auto|].
  destruct H as [Hsum [Hl Hr]].
  simpl.
  destruct (Z.ltb seq key).
  - apply balance_valid_sizes; auto.
  - destruct (Z.gtb seq key).
    + apply balance_valid_sizes; auto.
    + destruct t1, t2.
      * simpl; auto.
      * exact Hr.
      * exact Hl.
      * destruct (min_node (Node h1 key1 oid1 sz1 sum_sz1 t2_1 t2_2)) as [[min_k min_oid] min_s] eqn:Hmin.
        apply balance_valid_sizes.
        -- exact Hl.
        -- apply valid_sizes_remove_min. exact Hr.
Qed.

Lemma get_position_tree_queue_rev_list_go : forall tr seq oid acc pos,
  BST tr ->
  valid_sizes tr ->
  tree_oid_at tr seq oid = true ->
  In (oid, (pos + get_position_tree tr seq)%Z) (fst (queue_rev_list_go acc pos tr)).
Proof.
  intros tr seq oid acc pos Hbst Hvalid Hoid.
  generalize dependent acc. generalize dependent pos.
  induction tr; intros pos acc.
  - simpl in Hoid. discriminate.
  - destruct Hbst as [Hbst_l [Hbst_r [Hbst_ll Hbst_rr]]].
    rewrite queue_rev_list_go_Node by exact Hvalid.
    destruct Hvalid as [Hsum [Hvalid_l Hvalid_r]].
    simpl.
    destruct (Z.eqb seq key) eqn:Heq.
    + apply Z.eqb_eq in Heq; subst.
      destruct (Z.eqb oid0 oid) eqn:Hoid_eq.
      * apply Z.eqb_eq in Hoid_eq; subst.
        destruct (Z.ltb key key) eqn:Hlt; [apply Z.ltb_lt in Hlt; lia|].
        destruct (Z.gtb key key) eqn:Hgt; [apply Z.gtb_lt in Hgt; lia|].
        apply in_or_app. right. left. reflexivity.
      * simpl in Hoid.
        destruct (key <? key)%Z eqn:Hlt; [apply Z.ltb_lt in Hlt; lia|].
        destruct (key >? key)%Z eqn:Hgt; [apply Z.gtb_lt in Hgt; lia|].
        rewrite Hoid_eq in Hoid. destruct (key =? key)%Z eqn:Heq2; [discriminate|apply Z.eqb_neq in Heq2; lia].
    + destruct (Z.ltb seq key) eqn:Hlt.
      * apply in_or_app. right. right. apply in_or_app. left.
        simpl in Hoid. rewrite Heq in Hoid. rewrite Hlt in Hoid. apply IHtr1; auto.
      * assert (Hgt: (seq >? key)%Z = true) by (apply Z.gtb_lt; apply Z.ltb_ge in Hlt; apply Z.eqb_neq in Heq; lia).
        rewrite Hgt.
        apply in_or_app. left.
        replace (pos + (sz + tree_size tr1 + get_position_tree tr2 seq))%Z with (pos + tree_size tr1 + sz + get_position_tree tr2 seq)%Z by lia.
        simpl in Hoid. rewrite Heq in Hoid. rewrite Hlt in Hoid.
        apply IHtr2; auto.
Qed.

Lemma filter_and_shift_start_pos : forall l oid remove_qty is_full acc delta start_pos l' delta_l start_pos_l,
  MarketBook.filter_and_shift oid remove_qty is_full l acc delta start_pos = ((l', delta_l), start_pos_l) ->
  (exists pos, In (oid, pos) l /\ start_pos_l = pos) \/
  (~ In oid (map fst l) /\ start_pos_l = start_pos).
Proof.
  induction l; intros oid remove_qty is_full acc delta start_pos l' delta_l start_pos_l Hcancel.
  - simpl in Hcancel. inversion Hcancel. right. split; auto.
  - destruct a as [q_oid q_pos]. simpl in Hcancel.
    destruct (Z.eqb q_oid oid) eqn:Heq.
    + apply Z.eqb_eq in Heq; subst. left.
      apply IHl in Hcancel. destruct Hcancel as [[pos [Hin_pos Heq_pos]] | [Hnot Heq_pos]].
      * exists pos. split; auto. right. exact Hin_pos.
      * exists q_pos. split; auto. left. reflexivity.
    + apply IHl in Hcancel. destruct Hcancel as [[pos [Hin_pos Heq_pos]] | [Hnot Heq_pos]].
      * left. exists pos. split; auto. right. exact Hin_pos.
      * right. split; auto. intros [Hhd | Htl]; auto. apply Z.eqb_neq in Heq. auto.
Qed.

Lemma queue_rev_list_go_In_tree_oid_at : forall tr acc pos oid p,
  BST tr ->
  valid_sizes tr ->
  In (oid, p) (fst (queue_rev_list_go acc pos tr)) ->
  In (oid, p) acc \/ (exists seq, tree_oid_at tr seq oid = true /\ p = (pos + get_position_tree tr seq)%Z).
Proof.
  intros tr acc pos oid p Hbst Hvalid.
  generalize dependent acc. generalize dependent pos.
  induction tr; intros pos acc Hin.
  - simpl in Hin. left. exact Hin.
  - destruct Hbst as [Hbst_l [Hbst_r [Hbst_ll Hbst_rr]]].
    simpl in Hvalid. destruct Hvalid as [Hsum_sz [Hvalid_l Hvalid_r]].
    assert (Hnode_valid: valid_sizes (Node h key oid sz sum_sz tr1 tr2)) by (simpl; auto).
    rewrite queue_rev_list_go_Node in Hin; [|exact Hnode_valid]. simpl in Hin.
    apply in_app_or in Hin. destruct Hin as [Hin_tr2 | Hin_rem].
    + apply IHtr2 in Hin_tr2; auto. destruct Hin_tr2 as [Hin_nil | [seq' [Hoid_tr2 Heq_p]]].
      * contradiction.
      * right. exists seq'. split; [|rewrite Heq_p; simpl].
        -- simpl. destruct (seq' ?= key)%Z eqn:Hcmp.
           ++ assert (Heq_k: seq' = key) by (apply Z.compare_eq; exact Hcmp). subst.
              assert (Hnot: ForallTree (fun k _ _ => k <> key) tr2).
              { apply (ForallTree_impl tr2 (fun k' _ _ => (k' > key)%Z) (fun k _ _ => k <> key)); [exact Hbst_r | intros k0 o0 s0 Hk0; lia]. }
              pose proof (tree_oid_at_key_not_present tr2 key oid Hnot) as Hfalse.
              rewrite Hoid_tr2 in Hfalse. discriminate.
           ++ assert (Hlt_k: (seq' < key)%Z) by (apply Z.compare_lt_iff; exact Hcmp).
              assert (Hnot: ForallTree (fun k _ _ => k <> seq') tr2).
              { apply (ForallTree_impl tr2 (fun k' _ _ => (k' > key)%Z) (fun k _ _ => k <> seq')); [exact Hbst_r | intros k0 o0 s0 Hk0; lia]. }
              pose proof (tree_oid_at_key_not_present tr2 seq' oid Hnot) as Hfalse.
              rewrite Hoid_tr2 in Hfalse. discriminate.
           ++ assert (Heq_false: (seq' =? key)%Z = false).
              { apply Z.compare_gt_iff in Hcmp. apply Z.eqb_neq. lia. }
              assert (Hlt_false: (seq' <? key)%Z = false).
              { apply Z.compare_gt_iff in Hcmp. apply Z.ltb_ge. lia. }
              rewrite Heq_false, Hlt_false. exact Hoid_tr2.
        -- assert (Hgt: (seq' >? key)%Z = true).
           { destruct (seq' ?= key)%Z eqn:Hcmp.
             - assert (Heq_k: seq' = key) by (apply Z.compare_eq; exact Hcmp). subst.
               assert (Hnot: ForallTree (fun k _ _ => k <> key) tr2).
               { apply (ForallTree_impl tr2 (fun k' _ _ => (k' > key)%Z) (fun k _ _ => k <> key)); [exact Hbst_r | intros k0 o0 s0 Hk0; lia]. }
               pose proof (tree_oid_at_key_not_present tr2 key oid Hnot) as Hfalse.
               rewrite Hoid_tr2 in Hfalse. discriminate.
             - assert (Hlt_k: (seq' < key)%Z) by (apply Z.compare_lt_iff; exact Hcmp).
               assert (Hnot: ForallTree (fun k _ _ => k <> seq') tr2).
               { apply (ForallTree_impl tr2 (fun k' _ _ => (k' > key)%Z) (fun k _ _ => k <> seq')); [exact Hbst_r | intros k0 o0 s0 Hk0; lia]. }
               pose proof (tree_oid_at_key_not_present tr2 seq' oid Hnot) as Hfalse.
               rewrite Hoid_tr2 in Hfalse. discriminate.
             - unfold Z.gtb. rewrite Hcmp. reflexivity.
           }
           assert (Hlt_false: (seq' <? key)%Z = false).
           { apply Z.gtb_lt in Hgt. apply Z.ltb_ge. lia. }
           rewrite Hlt_false, Hgt. lia.
    + destruct Hin_rem as [Heq_node | Hin_rem].
      * inversion Heq_node; subst. right. exists key. split.
        -- simpl. rewrite Z.eqb_refl. apply Z.eqb_refl.
        -- simpl.
           assert (Hlt: (key <? key)%Z = false) by (unfold Z.ltb; rewrite Z.compare_refl; reflexivity).
           assert (Hgt: (key >? key)%Z = false) by (unfold Z.gtb; rewrite Z.compare_refl; reflexivity).
           rewrite Hlt, Hgt. lia.
      * apply in_app_or in Hin_rem. destruct Hin_rem as [Hin_tr1 | Hin_acc].
        -- apply IHtr1 in Hin_tr1; auto. destruct Hin_tr1 as [Hin_nil | [seq' [Hoid_tr1 Heq_p]]].
           ++ contradiction.
           ++ right. exists seq'. split.
              ** simpl. assert (Hlt: (seq' <? key)%Z = true).
                 { destruct (Z.ltb seq' key) eqn:Hlt_eq; auto.
                   apply Z.ltb_ge in Hlt_eq.
                   assert (Hnot: ForallTree (fun k _ _ => k <> seq') tr1).
                   { apply (ForallTree_impl tr1 (fun k' _ _ => (k' < key)%Z) (fun k _ _ => k <> seq')); [exact Hbst_l | intros k0 o0 s0 Hk0; lia]. }
                   pose proof (tree_oid_at_key_not_present tr1 seq' oid Hnot) as Hfalse.
                   rewrite Hoid_tr1 in Hfalse. discriminate.
                 }
                 assert (Heq_false: (seq' =? key)%Z = false).
                 { apply Z.ltb_lt in Hlt. apply Z.eqb_neq. lia. }
                 rewrite Heq_false, Hlt. exact Hoid_tr1.
              ** rewrite Heq_p. simpl.
                 assert (Hlt: (seq' <? key)%Z = true).
                 { destruct (Z.ltb seq' key) eqn:Hlt_eq; auto.
                   apply Z.ltb_ge in Hlt_eq.
                   assert (Hnot: ForallTree (fun k _ _ => k <> seq') tr1).
                   { apply (ForallTree_impl tr1 (fun k' _ _ => (k' < key)%Z) (fun k _ _ => k <> seq')); [exact Hbst_l | intros k0 o0 s0 Hk0; lia]. }
                   pose proof (tree_oid_at_key_not_present tr1 seq' oid Hnot) as Hfalse.
                   rewrite Hoid_tr1 in Hfalse. discriminate.
                 }
                 rewrite Hlt. lia.
        -- left. exact Hin_acc.
Qed.

Lemma tree_oid_at_In_queue_rev_list_go : forall tr acc pos oid seq,
  BST tr ->
  valid_sizes tr ->
  tree_oid_at tr seq oid = true ->
  In (oid, (pos + get_position_tree tr seq)%Z) (fst (queue_rev_list_go acc pos tr)).
Proof.
  intros tr acc pos oid seq Hbst Hvalid Hoid.
  generalize dependent acc. generalize dependent pos.
  induction tr; intros pos acc.
  - simpl in Hoid. discriminate.
  - destruct Hbst as [Hbst_l [Hbst_r [Hbst_ll Hbst_rr]]].
    simpl in Hvalid. destruct Hvalid as [Hsum_sz [Hvalid_l Hvalid_r]].
    assert (Hnode_valid: valid_sizes (Node h key oid0 sz sum_sz tr1 tr2)) by (simpl; auto).
    rewrite queue_rev_list_go_Node; [|exact Hnode_valid].
    simpl. simpl in Hoid. destruct (seq =? key)%Z eqn:Heq.
    + apply Z.eqb_eq in Heq; subst. apply Z.eqb_eq in Hoid; subst.
      assert (Hgt: (key >? key)%Z = false) by (unfold Z.gtb; rewrite Z.compare_refl; reflexivity).
      assert (Hlt: (key <? key)%Z = false) by (unfold Z.ltb; rewrite Z.compare_refl; reflexivity).
      rewrite Hlt, Hgt. apply in_or_app. right. left. reflexivity.
    + destruct (seq <? key)%Z eqn:Hlt.
      * apply in_or_app. right. right. apply in_or_app. left. apply IHtr1; auto.
      * assert (Hgt: (seq >? key)%Z = true).
        { apply Z.ltb_ge in Hlt. apply Z.eqb_neq in Heq. apply Z.gtb_lt. lia. }
        rewrite Hgt. apply in_or_app. left.
        assert (Hpos_eq: (pos + (sz + tree_size tr1 + get_position_tree tr2 seq))%Z = (pos + tree_size tr1 + sz + get_position_tree tr2 seq)%Z) by lia.
        rewrite Hpos_eq. apply IHtr2; auto.
Qed.

Lemma filter_and_shift_spec_app : forall L1 L2 oid remove_qty delta start_pos,
  ~ In oid (map fst L1) ->
  MarketBook.filter_and_shift_spec oid remove_qty false (L1 ++ L2) delta start_pos =
  let '(l2', fd, fs) := MarketBook.filter_and_shift_spec oid remove_qty false L2 delta start_pos in
  (map (fun '(o, p) => (o, (p + delta)%Z)) L1 ++ l2', fd, fs).
Proof.
  induction L1; intros L2 oid remove_qty delta start_pos Hnot.
  - simpl. destruct (MarketBook.filter_and_shift_spec oid remove_qty false L2 delta start_pos) as [[? ?] ?]. reflexivity.
  - destruct a as [o p]. simpl in *.
    assert (Hneq: (o =? oid)%Z = false).
    { apply Z.eqb_neq. intro H. apply Hnot. left. auto. }
    rewrite Hneq.
    rewrite IHL1; auto.
    destruct (MarketBook.filter_and_shift_spec oid remove_qty false L2 delta start_pos) as [[? ?] ?].
    reflexivity.
Qed.

Lemma filter_and_shift_spec_tail : forall L2 oid remove_qty target_pos delta,
  ~ In oid (map fst L2) ->
  MarketBook.filter_and_shift_spec oid remove_qty false L2 delta target_pos =
  (map (fun '(o, p) => (o, (p + delta)%Z)) L2, delta, target_pos).
Proof.
  induction L2; intros oid remove_qty target_pos delta Hnot.
  - simpl. reflexivity.
  - destruct a as [o p]. simpl in *.
    assert (Hneq: (o =? oid)%Z = false).
    { apply Z.eqb_neq. intro H. apply Hnot. left. auto. }
    rewrite Hneq.
    rewrite IHL2; auto.
Qed.

Lemma filter_and_shift_spec_split : forall L1 L2 oid remove_qty target_pos,
  ~ In oid (map fst L1) ->
  ~ In oid (map fst L2) ->
  MarketBook.filter_and_shift_spec oid remove_qty false (L1 ++ [(oid, target_pos)] ++ L2) 0 0 =
  (L1 ++ [(oid, target_pos)] ++ map (fun '(o, p) => (o, (p - remove_qty)%Z)) L2, (- remove_qty)%Z, target_pos).
Proof.
  intros.
  rewrite filter_and_shift_spec_app; auto.
  simpl. rewrite Z.eqb_refl.
  rewrite filter_and_shift_spec_tail; auto.
  assert (Hmap: map (fun '(o, p) => (o, (p + 0)%Z)) L1 = L1).
  { rewrite <- map_id. apply map_ext. intros [o p]. f_equal. lia. }
  rewrite Hmap.
  reflexivity.
Qed.

Lemma filter_and_shift_spec_fd_not_in : forall L oid remove_qty delta start_pos fd fs spec_q is_full,
  ~ In oid (map fst L) ->
  MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos = (spec_q, fd, fs) ->
  fd = delta.
Proof.
  induction L; intros oid remove_qty delta start_pos fd fs spec_q is_full Hnot Hspec.
  - simpl in Hspec. inversion Hspec. reflexivity.
  - destruct a as [o p]. simpl in *.
    assert (Hneq: (o =? oid)%Z = false).
    { apply Z.eqb_neq. intro H. apply Hnot. left. auto. }
    rewrite Hneq in Hspec.
    destruct (MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
    inversion Hspec. subst.
    eapply IHL; eauto.
Qed.

Lemma filter_and_shift_spec_fs_not_in : forall L oid remove_qty delta start_pos fd fs spec_q is_full,
  ~ In oid (map fst L) ->
  MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos = (spec_q, fd, fs) ->
  fs = start_pos.
Proof.
  induction L; intros oid remove_qty delta start_pos fd fs spec_q is_full Hnot Hspec.
  - simpl in Hspec. inversion Hspec. reflexivity.
  - destruct a as [o p]. simpl in *.
    assert (Hneq: (o =? oid)%Z = false).
    { apply Z.eqb_neq. intro H. apply Hnot. left. auto. }
    rewrite Hneq in Hspec.
    destruct (MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
    inversion Hspec. subst.
    eapply IHL; eauto.
Qed.

Lemma filter_and_shift_spec_fs_eq : forall L oid remove_qty delta start_pos fd fs spec_q q_pos is_full,
  In (oid, q_pos) L ->
  (forall p, In (oid, p) L -> p = q_pos) ->
  MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos = (spec_q, fd, fs) ->
  fs = q_pos.
Proof.
  induction L; intros oid remove_qty delta start_pos fd fs spec_q q_pos is_full Hin Hall Hspec.
  - inversion Hin.
  - destruct a as [o p]. simpl in *.
    destruct (o =? oid)%Z eqn:Heq.
    + apply Z.eqb_eq in Heq. subst.
      assert (Hp: p = q_pos).
      { apply Hall. left. reflexivity. }
      subst p.
      destruct (MarketBook.filter_and_shift_spec oid remove_qty is_full L (Z.opp remove_qty) q_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      destruct (in_dec Z.eq_dec oid (map fst L)) as [Hyes | Hno].
      * apply in_map_iff in Hyes. destruct Hyes as [[o' p'] [Hfst Hin_L]]. simpl in Hfst. subst o'.
        assert (Hp': p' = q_pos). { apply Hall. right. exact Hin_L. }
        subst p'.
        eapply IHL with (spec_q := new_spec_q) (fd := fd); eauto.
      * eapply filter_and_shift_spec_fs_not_in; eauto.
    + destruct (MarketBook.filter_and_shift_spec oid remove_qty is_full L delta start_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      eapply IHL.
      * destruct Hin as [Hhd | Htl].
        -- inversion Hhd. subst. apply Z.eqb_neq in Heq. exfalso. apply Heq. reflexivity.
        -- exact Htl.
      * intros p' Hin_p'. apply Hall. right. exact Hin_p'.
      * exact Hrest.
Qed.

Lemma filter_and_shift_spec_fd_false : forall L oid remove_qty delta start_pos fd fs spec_q,
  In oid (map fst L) ->
  MarketBook.filter_and_shift_spec oid remove_qty false L delta start_pos = (spec_q, fd, fs) ->
  fd = (- remove_qty)%Z.
Proof.
  induction L; intros oid remove_qty delta start_pos fd fs spec_q Hin Hspec.
  - inversion Hin.
  - destruct a as [o p]. simpl in *.
    destruct (o =? oid)%Z eqn:Heq.
    + apply Z.eqb_eq in Heq. subst.
      destruct (MarketBook.filter_and_shift_spec oid remove_qty false L (- remove_qty)%Z p) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      destruct (in_dec Z.eq_dec oid (map fst L)) as [Hyes | Hno].
      * eapply IHL; eauto.
      * eapply filter_and_shift_spec_fd_not_in; eauto.
    + destruct (MarketBook.filter_and_shift_spec oid remove_qty false L delta start_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      eapply IHL; eauto.
      destruct Hin; auto. inversion H. subst. apply Z.eqb_neq in Heq. contradiction.
Qed.

Lemma filter_and_shift_spec_fd_true : forall L oid remove_qty delta start_pos fd fs spec_q,
  In oid (map fst L) ->
  MarketBook.filter_and_shift_spec oid remove_qty true L delta start_pos = (spec_q, fd, fs) ->
  fd = (- remove_qty)%Z.
Proof.
  induction L; intros oid remove_qty delta start_pos fd fs spec_q Hin Hspec.
  - inversion Hin.
  - destruct a as [o p]. simpl in *.
    destruct (o =? oid)%Z eqn:Heq.
    + apply Z.eqb_eq in Heq. subst.
      destruct (MarketBook.filter_and_shift_spec oid remove_qty true L (- remove_qty)%Z p) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      destruct (in_dec Z.eq_dec oid (map fst L)) as [Hyes | Hno].
      * eapply IHL; eauto.
      * eapply filter_and_shift_spec_fd_not_in; eauto.
    + destruct (MarketBook.filter_and_shift_spec oid remove_qty true L delta start_pos) as [[new_spec_q new_fd] new_fs] eqn:Hrest.
      inversion Hspec. subst.
      eapply IHL; eauto.
      destruct Hin; auto. inversion H. subst. apply Z.eqb_neq in Heq. contradiction.
Qed.




(* ================================================================== *)
(* In-order flattening: replaces the two previously-admitted lemmas.    *)
(* The original statements were FALSE (see refutations in the audit):  *)
(*  - update_size needs the oid to be unique in the tree;               *)
(*  - delete needs remove_qty to equal the deleted node's size.         *)
(* ================================================================== *)

Fixpoint flat (t : tree) : list (Z * Z * Z) :=
  match t with
  | Leaf => []
  | Node _ k o s _ l r => flat l ++ [(k, o, s)] ++ flat r
  end.

Fixpoint posify (pos : Z) (l : list (Z * Z * Z)) : list (Z * Z) :=
  match l with
  | [] => []
  | (_, o, s) :: t => (o, pos) :: posify (pos + s)%Z t
  end.

Fixpoint sumsz (l : list (Z * Z * Z)) : Z :=
  match l with
  | [] => 0%Z
  | (_, _, s) :: t => (s + sumsz t)%Z
  end.

Fixpoint tree_sz_at (t : tree) (seq : Z) : option Z :=
  match t with
  | Leaf => None
  | Node _ k _ s _ l r =>
      if Z.eqb seq k then Some s
      else if Z.ltb seq k then tree_sz_at l seq
      else tree_sz_at r seq
  end.

Lemma sumsz_app : forall A B, sumsz (A ++ B) = (sumsz A + sumsz B)%Z.
Proof. induction A as [|[[k o] s] A IH]; intros B; simpl; [lia|]. rewrite IH. lia. Qed.

Lemma posify_app : forall A B pos,
  posify pos (A ++ B) = posify pos A ++ posify (pos + sumsz A)%Z B.
Proof.
  induction A as [|[[k o] s] A IH]; intros B pos; simpl.
  - rewrite Z.add_0_r. reflexivity.
  - f_equal. rewrite IH. f_equal. f_equal. lia.
Qed.

Lemma posify_minus : forall B y r,
  posify y B = map (fun '(o, p) => (o, (p - r)%Z)) (posify (y + r)%Z B).
Proof.
  induction B as [|[[k o] s] B IH]; intros y r; simpl; [reflexivity|].
  f_equal; [f_equal; lia|].
  rewrite (IH (y + s)%Z r). f_equal. f_equal. lia.
Qed.

Lemma posify_fst : forall L pos, map fst (posify pos L) = map (fun '(_, o, _) => o) L.
Proof. induction L as [|[[k o] s] L IH]; intros pos; simpl; [reflexivity|]. f_equal. apply IH. Qed.

Lemma go_flat : forall t acc pos,
  queue_rev_list_go acc pos t = (rev (posify pos (flat t)) ++ acc, (pos + sumsz (flat t))%Z).
Proof.
  induction t as [|h k o s ss l IHl r IHr]; intros acc pos.
  - simpl. f_equal. lia.
  - simpl queue_rev_list_go. rewrite IHl. cbn beta iota. rewrite IHr.
    simpl flat. rewrite posify_app. simpl posify. rewrite !sumsz_app. simpl sumsz.
    rewrite rev_app_distr. simpl rev. f_equal.
    + rewrite <- !app_assoc. simpl. reflexivity.
    + lia.
Qed.

Lemma flat_make_node : forall k o s l r, flat (make_node k o s l r) = flat l ++ [(k, o, s)] ++ flat r.
Proof. reflexivity. Qed.

Lemma flat_balance : forall k o s l r, flat (balance k o s l r) = flat l ++ [(k, o, s)] ++ flat r.
Proof.
  intros k o s l r. unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [|hl lk lo ls lss ll lr]; [reflexivity|].
    destruct (Z.geb (height ll) (height lr)).
    + simpl; repeat (rewrite <- app_assoc; simpl); reflexivity.
    + destruct lr as [|hlr lrk lro lrs lrss lrl lrr]; [reflexivity|].
      simpl; repeat (rewrite <- app_assoc; simpl); reflexivity.
  - destruct (Z.gtb (height r) (height l + 2)); [|reflexivity].
    destruct r as [|hr rk ro rs rss rl rr]; [reflexivity|].
    destruct (Z.geb (height rr) (height rl)).
    + simpl; repeat (rewrite <- app_assoc; simpl); reflexivity.
    + destruct rl as [|hrl rlk rlo rls rlss rll rlr]; [reflexivity|].
      simpl; repeat (rewrite <- app_assoc; simpl); reflexivity.
Qed.

Lemma ForallTree_flat : forall P t, ForallTree P t -> forall k o s, In (k, o, s) (flat t) -> P k o s.
Proof.
  intros P t H. induction H; intros k' o' s' Hin; simpl in Hin; [contradiction|].
  apply in_app_or in Hin. destruct Hin as [Hin|[Heq|Hin]]; eauto.
  inversion Heq; subst; auto.
Qed.

Lemma map_id_keys : forall (f : Z * Z * Z -> Z * Z * Z) L,
  (forall x, In x L -> f x = x) -> map f L = L.
Proof. induction L; intros H; simpl; [reflexivity|]. rewrite H by (left; auto). f_equal. apply IHL. intros; apply H; right; auto. Qed.

Lemma filter_id_keys : forall (f : Z * Z * Z -> bool) L,
  (forall x, In x L -> f x = true) -> filter f L = L.
Proof. induction L; intros H; simpl; [reflexivity|]. rewrite H by (left; auto). f_equal. apply IHL. intros; apply H; right; auto. Qed.

Definition upd_key (seq rq : Z) : Z * Z * Z -> Z * Z * Z :=
  fun '(k, o, s) => if Z.eqb k seq then (k, o, (s - rq)%Z) else (k, o, s).

Definition keep_key (seq : Z) : Z * Z * Z -> bool :=
  fun '(k, _, _) => negb (Z.eqb k seq).

Ltac keys_ne H :=
  let k' := fresh "k" in let o' := fresh "o" in let s' := fresh "s" in let Hin := fresh "Hin" in
  intros [[k' o'] s'] Hin; specialize (H _ _ _ Hin); cbn beta in H; simpl;
  match goal with |- context[Z.eqb ?a ?b] => destruct (Z.eqb_spec a b); [lia|reflexivity] end.

Lemma flat_update : forall t seq rq, BST t ->
  flat (update_size_tree t seq rq) = map (upd_key seq rq) (flat t).
Proof.
  induction t as [|h k o s ss l IHl r IHr]; intros seq rq Hbst; [reflexivity|].
  simpl in Hbst. destruct Hbst as [Hl [Hr [Hbl Hbr]]].
  assert (HL := ForallTree_flat _ _ Hl). assert (HR := ForallTree_flat _ _ Hr).
  simpl update_size_tree. simpl flat. rewrite !map_app. cbn [map].
  destruct (Z.ltb_spec seq k).
  - rewrite flat_balance, IHl by auto.
    rewrite (map_id_keys (upd_key seq rq) (flat r)) by keys_ne HR.
    simpl. destruct (Z.eqb_spec k seq); [lia|reflexivity].
  - destruct (Z.gtb_spec seq k).
    + rewrite flat_balance, IHr by auto.
      rewrite (map_id_keys (upd_key seq rq) (flat l)) by keys_ne HL.
      simpl. destruct (Z.eqb_spec k seq); [lia|reflexivity].
    + assert (k = seq) by lia. subst k. rewrite flat_make_node.
      rewrite (map_id_keys (upd_key seq rq) (flat l)) by keys_ne HL.
      rewrite (map_id_keys (upd_key seq rq) (flat r)) by keys_ne HR.
      simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma flat_remove_min : forall t, t <> Leaf ->
  flat t = min_node t :: flat (remove_min t).
Proof.
  induction t as [|h k o s ss l IHl r IHr]; intros Hne; [congruence|].
  destruct l as [|hl lk lo ls lss ll lr].
  - reflexivity.
  - change (min_node (Node h k o s ss (Node hl lk lo ls lss ll lr) r))
      with (min_node (Node hl lk lo ls lss ll lr)).
    change (remove_min (Node h k o s ss (Node hl lk lo ls lss ll lr) r))
      with (balance k o s (remove_min (Node hl lk lo ls lss ll lr)) r).
    rewrite flat_balance. change (flat (Node h k o s ss (Node hl lk lo ls lss ll lr) r))
      with (flat (Node hl lk lo ls lss ll lr) ++ [(k, o, s)] ++ flat r).
    rewrite IHl by congruence. reflexivity.
Qed.

Lemma flat_delete : forall t seq, BST t ->
  flat (delete_tree t seq) = filter (keep_key seq) (flat t).
Proof.
  induction t as [|h k o s ss l IHl r IHr]; intros seq Hbst; [reflexivity|].
  simpl in Hbst. destruct Hbst as [Hl [Hr [Hbl Hbr]]].
  assert (HL := ForallTree_flat _ _ Hl). assert (HR := ForallTree_flat _ _ Hr).
  simpl delete_tree. simpl flat. rewrite !filter_app. cbn [filter].
  destruct (Z.ltb_spec seq k).
  - rewrite flat_balance, IHl by auto.
    rewrite (filter_id_keys (keep_key seq) (flat r)) by keys_ne HR.
    simpl. destruct (Z.eqb_spec k seq); [lia|reflexivity].
  - destruct (Z.gtb_spec seq k).
    + rewrite flat_balance, IHr by auto.
      rewrite (filter_id_keys (keep_key seq) (flat l)) by keys_ne HL.
      simpl. destruct (Z.eqb_spec k seq); [lia|reflexivity].
    + assert (k = seq) by lia. subst k.
      rewrite (filter_id_keys (keep_key seq) (flat l)) by keys_ne HL.
      rewrite (filter_id_keys (keep_key seq) (flat r)) by keys_ne HR.
      simpl. rewrite Z.eqb_refl. simpl.
      destruct l as [|hl lk lo ls lss ll lr]; destruct r as [|hr rk ro rs rss rl rr];
        try reflexivity; try (simpl; rewrite ?app_nil_r; reflexivity).
      remember (Node hr rk ro rs rss rl rr) as rn.
      assert (Hrn: rn <> Leaf) by (subst; congruence).
      destruct (min_node rn) as [[mk mo] ms] eqn:Hmin.
      rewrite flat_balance. rewrite (flat_remove_min rn Hrn), Hmin. reflexivity.
Qed.

Lemma in_flat_oid_at : forall t k o s, BST t -> In (k, o, s) (flat t) -> tree_oid_at t k o = true.
Proof.
  induction t as [|h key oid sz ss l IHl r IHr]; intros k o s Hbst Hin; simpl in Hin; [contradiction|].
  simpl in Hbst. destruct Hbst as [Hl [Hr [Hbl Hbr]]].
  assert (HL := ForallTree_flat _ _ Hl). assert (HR := ForallTree_flat _ _ Hr).
  simpl. apply in_app_or in Hin. destruct Hin as [Hin|[Heq|Hin]].
  - specialize (HL _ _ _ Hin). simpl in HL.
    replace (Z.eqb k key) with false by (symmetry; apply Z.eqb_neq; lia).
    replace (Z.ltb k key) with true by (symmetry; apply Z.ltb_lt; lia). eauto.
  - inversion Heq; subst. rewrite !Z.eqb_refl. reflexivity.
  - specialize (HR _ _ _ Hin). simpl in HR.
    replace (Z.eqb k key) with false by (symmetry; apply Z.eqb_neq; lia).
    replace (Z.ltb k key) with false by (symmetry; apply Z.ltb_ge; lia). eauto.
Qed.

Lemma flat_decompose : forall t seq oid, BST t -> tree_oid_at t seq oid = true ->
  exists A s B, flat t = A ++ (seq, oid, s) :: B /\
    (forall k o s', In (k, o, s') A -> (k < seq)%Z) /\
    (forall k o s', In (k, o, s') B -> (k > seq)%Z) /\
    tree_sz_at t seq = Some s.
Proof.
  induction t as [|h key o sz ss l IHl r IHr]; intros seq oid Hbst Hat; [discriminate|].
  simpl in Hbst. destruct Hbst as [Hl [Hr [Hbl Hbr]]].
  assert (HL := ForallTree_flat _ _ Hl). assert (HR := ForallTree_flat _ _ Hr).
  simpl in Hat. simpl flat. simpl tree_sz_at.
  destruct (Z.eqb_spec seq key) as [Heq|Hne].
  - subst key. apply Z.eqb_eq in Hat. subst o.
    exists (flat l), sz, (flat r).
    split; [reflexivity|]. split; [|split].
    + intros k o' s' Hin. exact (HL _ _ _ Hin).
    + intros k o' s' Hin. exact (HR _ _ _ Hin).
    + reflexivity.
  - destruct (Z.ltb_spec seq key) as [Hlt|Hge].
    + destruct (IHl seq oid Hbl Hat) as [A [s [B [Hf [HA [HB Hsz]]]]]].
      exists A, s, (B ++ (key, o, sz) :: flat r).
      split; [rewrite Hf, <- app_assoc; reflexivity|]. split; [exact HA|]. split; [|exact Hsz].
      intros k o' s' Hin. apply in_app_or in Hin. destruct Hin as [Hin|[Heq|Hin]].
      * exact (HB _ _ _ Hin).
      * inversion Heq; subst; lia.
      * specialize (HR _ _ _ Hin). cbn beta in HR. lia.
    + destruct (IHr seq oid Hbr Hat) as [A [s [B [Hf [HA [HB Hsz]]]]]].
      exists (flat l ++ (key, o, sz) :: A), s, B.
      split; [rewrite Hf, <- app_assoc; reflexivity|]. split; [|split; [exact HB|exact Hsz]].
      intros k o' s' Hin. apply in_app_or in Hin. destruct Hin as [Hin|[Heq|Hin]].
      * specialize (HL _ _ _ Hin). cbn beta in HL. lia.
      * inversion Heq; subst; lia.
      * exact (HA _ _ _ Hin).
Qed.

Lemma fss_app_gen : forall L1 L2 oid rq full delta start_pos,
  ~ In oid (map fst L1) ->
  MarketBook.filter_and_shift_spec oid rq full (L1 ++ L2) delta start_pos =
  let '(l2', fd, fs) := MarketBook.filter_and_shift_spec oid rq full L2 delta start_pos in
  (map (fun '(o, p) => (o, (p + delta)%Z)) L1 ++ l2', fd, fs).
Proof.
  induction L1; intros L2 oid rq full delta start_pos Hnot.
  - simpl. destruct (MarketBook.filter_and_shift_spec oid rq full L2 delta start_pos) as [[? ?] ?]. reflexivity.
  - destruct a as [o p]. simpl in *.
    replace (Z.eqb o oid) with false by (symmetry; apply Z.eqb_neq; intro; apply Hnot; left; auto).
    rewrite IHL1 by auto.
    destruct (MarketBook.filter_and_shift_spec oid rq full L2 delta start_pos) as [[? ?] ?]. reflexivity.
Qed.

Lemma fss_tail_gen : forall L2 oid rq full delta tp,
  ~ In oid (map fst L2) ->
  MarketBook.filter_and_shift_spec oid rq full L2 delta tp =
  (map (fun '(o, p) => (o, (p + delta)%Z)) L2, delta, tp).
Proof.
  induction L2; intros oid rq full delta tp Hnot; [reflexivity|].
  destruct a as [o p]. simpl in *.
  replace (Z.eqb o oid) with false by (symmetry; apply Z.eqb_neq; intro; apply Hnot; left; auto).
  rewrite IHL2 by auto. reflexivity.
Qed.

Lemma fss_split_gen : forall L1 L2 oid rq full tp,
  ~ In oid (map fst L1) -> ~ In oid (map fst L2) ->
  MarketBook.filter_and_shift_spec oid rq full (L1 ++ (oid, tp) :: L2) 0 0 =
  (L1 ++ (if full then [] else [(oid, tp)]) ++ map (fun '(o, p) => (o, (p - rq)%Z)) L2, (- rq)%Z, tp).
Proof.
  intros L1 L2 oid rq full tp H1 H2.
  rewrite fss_app_gen by auto. simpl. rewrite Z.eqb_refl.
  rewrite fss_tail_gen by auto.
  assert (Hm0 : map (fun '(o, p) => (o, (p + 0)%Z)) L1 = L1).
  { rewrite <- map_id. apply map_ext. intros [o p]. f_equal; lia. }
  assert (Hm : map (fun '(o, p) => (o, (p + - rq)%Z)) L2 = map (fun '(o, p) => (o, (p - rq)%Z)) L2).
  { apply map_ext. intros [o p]. f_equal; lia. }
  rewrite Hm0, Hm. destruct full; reflexivity.
Qed.

(* Shared setup: decompose the traversal around the unique target. *)
Lemma target_split : forall tr seq oid pos,
  BST tr -> tree_oid_at tr seq oid = true ->
  (forall seq', tree_oid_at tr seq' oid = true -> seq' = seq) ->
  exists A s B,
    flat tr = A ++ (seq, oid, s) :: B /\
    tree_sz_at tr seq = Some s /\
    (forall k o s', In (k, o, s') A -> (k < seq)%Z) /\
    (forall k o s', In (k, o, s') B -> (k > seq)%Z) /\
    ~ In oid (map fst (posify pos A)) /\
    (forall p, ~ In oid (map fst (posify p B))).
Proof.
  intros tr seq oid pos Hbst Hat Huniq.
  destruct (flat_decompose tr seq oid Hbst Hat) as [A [s [B [Hf [HA [HB Hsz]]]]]].
  exists A, s, B. repeat split; auto.
  - rewrite posify_fst. intro Hin. apply in_map_iff in Hin. destruct Hin as [[[k o] s'] [Ho Hin]]. simpl in Ho. subst o.
    assert (Hk := HA _ _ _ Hin).
    assert (Hat' : tree_oid_at tr k oid = true).
    { apply (in_flat_oid_at tr k oid s' Hbst). rewrite Hf. apply in_or_app. left. exact Hin. }
    specialize (Huniq _ Hat'). lia.
  - intros p. rewrite posify_fst. intro Hin. apply in_map_iff in Hin. destruct Hin as [[[k o] s'] [Ho Hin]]. simpl in Ho. subst o.
    assert (Hk := HB _ _ _ Hin).
    assert (Hat' : tree_oid_at tr k oid = true).
    { apply (in_flat_oid_at tr k oid s' Hbst). rewrite Hf. apply in_or_app. right. right. exact Hin. }
    specialize (Huniq _ Hat'). lia.
Qed.

Lemma queue_rev_list_go_update_size : forall tr seq remove_qty oid acc pos,
  BST tr ->
  valid_sizes tr ->
  tree_oid_at tr seq oid = true ->
  (forall seq', tree_oid_at tr seq' oid = true -> seq' = seq) ->
  queue_rev_list_go acc pos (update_size_tree tr seq remove_qty) =
  let (orig_list, orig_pos) := queue_rev_list_go [] pos tr in
  let '(spec_q, _, _) := MarketBook.filter_and_shift_spec oid remove_qty false (rev orig_list) 0 0 in
  (rev spec_q ++ acc, (orig_pos - remove_qty)%Z).
Proof.
  intros tr seq rq oid acc pos Hbst _ Hat Huniq.
  destruct (target_split tr seq oid pos Hbst Hat Huniq) as [A [s [B [Hf [_ [HA [HB [HnA HnB]]]]]]]].
  rewrite !go_flat. rewrite flat_update by auto. rewrite Hf.
  rewrite app_nil_r, rev_involutive.
  rewrite posify_app. simpl posify.
  rewrite fss_split_gen by auto.
  rewrite map_app. simpl map. rewrite Z.eqb_refl.
  rewrite (map_id_keys _ A) by keys_ne HA.
  rewrite (map_id_keys _ B) by keys_ne HB.
  rewrite posify_app. simpl posify. rewrite !sumsz_app. simpl sumsz.
  f_equal.
  - f_equal. f_equal. f_equal. f_equal. simpl. f_equal.
    rewrite (posify_minus B (pos + sumsz A + (s - rq))%Z rq).
    replace (pos + sumsz A + (s - rq) + rq)%Z with (pos + sumsz A + s)%Z by lia. reflexivity.
  - lia.
Qed.

Lemma queue_rev_list_go_delete : forall tr seq remove_qty oid acc pos,
  BST tr ->
  valid_sizes tr ->
  tree_oid_at tr seq oid = true ->
  (forall seq', tree_oid_at tr seq' oid = true -> seq' = seq) ->
  tree_sz_at tr seq = Some remove_qty ->
  queue_rev_list_go acc pos (delete_tree tr seq) =
  let (orig_list, orig_pos) := queue_rev_list_go [] pos tr in
  let '(spec_q, _, _) := MarketBook.filter_and_shift_spec oid remove_qty true (rev orig_list) 0 0 in
  (rev spec_q ++ acc, (orig_pos - remove_qty)%Z).
Proof.
  intros tr seq rq oid acc pos Hbst _ Hat Huniq Hsz.
  destruct (target_split tr seq oid pos Hbst Hat Huniq) as [A [s [B [Hf [Hs [HA [HB [HnA HnB]]]]]]]].
  rewrite Hsz in Hs. inversion Hs; subst s.
  rewrite !go_flat. rewrite flat_delete by auto. rewrite Hf.
  rewrite app_nil_r, rev_involutive.
  rewrite posify_app. simpl posify.
  rewrite fss_split_gen by auto.
  rewrite filter_app. simpl filter. rewrite Z.eqb_refl. simpl.
  rewrite (filter_id_keys _ A) by keys_ne HA.
  rewrite (filter_id_keys _ B) by keys_ne HB.
  rewrite posify_app. rewrite !sumsz_app. simpl sumsz.
  f_equal.
  - f_equal. f_equal. f_equal. simpl.
    rewrite (posify_minus B (pos + sumsz A)%Z rq).
    replace (pos + sumsz A + rq)%Z with (pos + sumsz A + rq)%Z by lia. reflexivity.
  - lia.
Qed.

Lemma cancel_queue_update_size : forall q oid seq remove_qty l' delta_l start_pos_l,
  ValidQueue q ->
  SizeAugmentedQueue.OrderMap.find oid (id_to_seq q) = Some seq ->
  MarketBook.cancel_queue oid remove_qty false (queue_rev_list q) = ((l', delta_l), start_pos_l) ->
  queue_rev_list {| q_tree := update_size_tree (q_tree q) seq remove_qty; id_to_seq := id_to_seq q; next_seq := next_seq q |} = l' /\
  Z.opp remove_qty = delta_l /\
  start_pos_l = get_position_tree (q_tree q) seq.
Proof.
  intros q oid seq remove_qty l' delta_l start_pos_l Hvalid Hfind Hcancel.
  destruct Hvalid as [Hbst [Hvalid_sizes [Hnext Hmap]]].
  assert (Hoid: tree_oid_at (q_tree q) seq oid = true) by (apply Hmap; exact Hfind).
  unfold queue_rev_list in *. simpl.
  assert (Huniq: forall seq', tree_oid_at (q_tree q) seq' oid = true -> seq' = seq).
  { intros seq' H'. apply Hmap in H'. rewrite Hfind in H'. congruence. }
  pose proof (queue_rev_list_go_update_size (q_tree q) seq remove_qty oid [] 0%Z Hbst Hvalid_sizes Hoid Huniq) as Hgo.
  unfold MarketBook.cancel_queue in Hcancel.
  rewrite MarketBook.filter_and_shift_equiv in Hcancel.
  destruct (queue_rev_list_go [] 0%Z (q_tree q)) as [orig_list orig_pos] eqn:Horig.
  destruct (MarketBook.filter_and_shift_spec oid remove_qty false (rev orig_list) 0%Z 0%Z) as [[spec_q fd] fs] eqn:Hspec.
  
  assert (H_in_list: In (oid, get_position_tree (q_tree q) seq) (rev orig_list)).
  { pose proof (tree_oid_at_In_queue_rev_list_go (q_tree q) [] 0%Z oid seq Hbst Hvalid_sizes Hoid) as Hin.
    rewrite Horig in Hin. simpl in Hin.
    assert (Hpos: (0 + get_position_tree (q_tree q) seq)%Z = get_position_tree (q_tree q) seq) by lia.
    rewrite <- Hpos in Hin. apply -> in_rev. exact Hin. }
  
  assert (H_in_map: In oid (map fst (rev orig_list))).
  { apply in_map_iff. exists (oid, get_position_tree (q_tree q) seq). split; auto. }
  
  assert (H_all_eq: forall p, In (oid, p) (rev orig_list) -> p = get_position_tree (q_tree q) seq).
  { intros p Hin_p. apply in_rev in Hin_p.
    assert (Hin_p' : In (oid, p) (fst (queue_rev_list_go [] 0%Z (q_tree q)))).
    { rewrite Horig. exact Hin_p. }
    pose proof (queue_rev_list_go_In_tree_oid_at (q_tree q) [] 0%Z oid p Hbst Hvalid_sizes Hin_p') as [Hin_nil | [seq' [Hoid' Hp]]].
    - inversion Hin_nil.
    - assert (Some seq' = Some seq) as Hseq_eq.
      { rewrite <- Hfind. symmetry. apply Hmap. exact Hoid'. }
      inversion Hseq_eq. subst seq'. lia. }

  pose proof (filter_and_shift_spec_fd_false _ _ _ _ _ _ _ _ H_in_map Hspec) as Hfd.
  assert (Hfs: fs = get_position_tree (q_tree q) seq).
  { eapply filter_and_shift_spec_fs_eq; eauto. }
  
  change (fst (orig_list, orig_pos)) with orig_list in Hcancel.
  rewrite Hspec in Hcancel.
  injection Hcancel as Hl' Hdelta Hpos_cancel.
  
  rewrite app_nil_r in Hl'. rewrite app_nil_r in Hgo.
  
  split.
  - apply (f_equal fst) in Hgo. rewrite Hl' in Hgo. exact Hgo.
  - split.
    + rewrite <- Hdelta. rewrite Hfd. reflexivity.
    + rewrite <- Hpos_cancel. exact Hfs.
Qed.

Lemma cancel_queue_delete_tree : forall q oid seq remove_qty l' delta_l start_pos_l,
  ValidQueue q ->
  SizeAugmentedQueue.OrderMap.find oid (id_to_seq q) = Some seq ->
  tree_sz_at (q_tree q) seq = Some remove_qty ->
  MarketBook.cancel_queue oid remove_qty true (queue_rev_list q) = ((l', delta_l), start_pos_l) ->
  queue_rev_list {| q_tree := delete_tree (q_tree q) seq; id_to_seq := SizeAugmentedQueue.OrderMap.remove oid (id_to_seq q); next_seq := next_seq q |} = l' /\
  Z.opp remove_qty = delta_l /\
  start_pos_l = get_position_tree (q_tree q) seq.
Proof.
  intros q oid seq remove_qty l' delta_l start_pos_l Hvalid Hfind Hsz Hcancel.
  destruct Hvalid as [Hbst [Hvalid_sizes [Hnext Hmap]]].
  assert (Hoid: tree_oid_at (q_tree q) seq oid = true) by (apply Hmap; exact Hfind).
  assert (Huniq: forall seq', tree_oid_at (q_tree q) seq' oid = true -> seq' = seq).
  { intros seq' H'. apply Hmap in H'. rewrite Hfind in H'. congruence. }
  unfold queue_rev_list in *. simpl.
  pose proof (queue_rev_list_go_delete (q_tree q) seq remove_qty oid [] 0%Z Hbst Hvalid_sizes Hoid Huniq Hsz) as Hgo.
  unfold MarketBook.cancel_queue in Hcancel.
  rewrite MarketBook.filter_and_shift_equiv in Hcancel.
  destruct (queue_rev_list_go [] 0%Z (q_tree q)) as [orig_list orig_pos] eqn:Horig.
  destruct (MarketBook.filter_and_shift_spec oid remove_qty true (rev orig_list) 0%Z 0%Z) as [[spec_q fd] fs] eqn:Hspec.
  
  assert (H_in_list: In (oid, get_position_tree (q_tree q) seq) (rev orig_list)).
  { pose proof (tree_oid_at_In_queue_rev_list_go (q_tree q) [] 0%Z oid seq Hbst Hvalid_sizes Hoid) as Hin.
    rewrite Horig in Hin. simpl in Hin.
    assert (Hpos: (0 + get_position_tree (q_tree q) seq)%Z = get_position_tree (q_tree q) seq) by lia.
    rewrite <- Hpos in Hin. apply -> in_rev. exact Hin. }
  
  assert (H_in_map: In oid (map fst (rev orig_list))).
  { apply in_map_iff. exists (oid, get_position_tree (q_tree q) seq). split; auto. }
  
  assert (H_all_eq: forall p, In (oid, p) (rev orig_list) -> p = get_position_tree (q_tree q) seq).
  { intros p Hin_p. apply in_rev in Hin_p.
    assert (Hin_p' : In (oid, p) (fst (queue_rev_list_go [] 0%Z (q_tree q)))).
    { rewrite Horig. exact Hin_p. }
    pose proof (queue_rev_list_go_In_tree_oid_at (q_tree q) [] 0%Z oid p Hbst Hvalid_sizes Hin_p') as [Hin_nil | [seq' [Hoid' Hp]]].
    - inversion Hin_nil.
    - assert (Some seq' = Some seq) as Hseq_eq.
      { rewrite <- Hfind. symmetry. apply Hmap. exact Hoid'. }
      inversion Hseq_eq. subst seq'. lia. }

  pose proof (filter_and_shift_spec_fd_true _ _ _ _ _ _ _ _ H_in_map Hspec) as Hfd.
  assert (Hfs: fs = get_position_tree (q_tree q) seq).
  { eapply filter_and_shift_spec_fs_eq; eauto. }
  
  change (fst (orig_list, orig_pos)) with orig_list in Hcancel.
  rewrite Hspec in Hcancel.
  injection Hcancel as Hl' Hdelta Hpos_cancel.
  
  rewrite app_nil_r in Hl'. rewrite app_nil_r in Hgo.
  
  split.
  - apply (f_equal fst) in Hgo. rewrite Hl' in Hgo. exact Hgo.
  - split.
    + rewrite <- Hdelta. rewrite Hfd. reflexivity.
    + rewrite <- Hpos_cancel. exact Hfs.
Qed.

Theorem tree_cancel_equiv : forall (q : queue_t) (oid remove_qty : Z) (is_full_remove : bool),
  ValidQueue q ->
  (* A full removal must remove exactly the resting quantity (MarketBook always
     passes the order's size when is_full_remove = true). Without this the
     theorem is false; see TreeCancelCounterexample.v. *)
  (is_full_remove = true -> forall seq,
     SizeAugmentedQueue.OrderMap.find oid (id_to_seq q) = Some seq ->
     tree_sz_at (q_tree q) seq = Some remove_qty) ->
  let '(q', delta, start_pos) := SizeAugmentedQueue.cancel oid remove_qty is_full_remove q in
  let '(l', delta_l, start_pos_l) := MarketBook.cancel_queue oid remove_qty is_full_remove (queue_rev_list q) in
  queue_rev_list q' = l' /\ delta = delta_l /\ start_pos = start_pos_l.
Proof.
  intros q oid remove_qty is_full_remove Hvalid Hfull_sz.
  destruct (SizeAugmentedQueue.cancel oid remove_qty is_full_remove q) as [[q' delta] start_pos] eqn:Hcancel_tree.
  (* Case split on whether oid is in the id_to_seq map *)
  destruct (SizeAugmentedQueue.OrderMap.find oid (id_to_seq q)) as [seq|] eqn:Hfind.
  - (* oid found with sequence seq *)
    destruct (MarketBook.cancel_queue oid remove_qty is_full_remove (queue_rev_list q)) as [[l' delta_l] start_pos_l] eqn:Hcancel.
    destruct is_full_remove.
    + pose proof (cancel_queue_delete_tree q oid seq remove_qty l' delta_l start_pos_l Hvalid Hfind (Hfull_sz eq_refl seq eq_refl) Hcancel) as Htree.
      unfold SizeAugmentedQueue.cancel in Hcancel_tree. rewrite Hfind in Hcancel_tree.
      inversion Hcancel_tree; subst.
      destruct Htree as [Htree_eq [Hdelta Hstart]].
      split; [exact Htree_eq | split; [exact Hdelta | symmetry; exact Hstart]].
    + pose proof (cancel_queue_update_size q oid seq remove_qty l' delta_l start_pos_l Hvalid Hfind Hcancel) as Htree.
      unfold SizeAugmentedQueue.cancel in Hcancel_tree. rewrite Hfind in Hcancel_tree.
      inversion Hcancel_tree; subst.
      destruct Htree as [Htree_eq [Hdelta Hstart]].
      split; [exact Htree_eq | split; [exact Hdelta | symmetry; exact Hstart]].
  - (* oid not found - queue is unchanged *)
    unfold SizeAugmentedQueue.cancel in Hcancel_tree. rewrite Hfind in Hcancel_tree.
    inversion Hcancel_tree. subst q' delta start_pos.
    unfold queue_rev_list. simpl.
    unfold MarketBook.cancel_queue.
    (* No element in traversal has oid as first component *)
    assert (Hnot : forall p, ~ In (oid, p) (fst (queue_rev_list_go [] 0%Z (q_tree q)))).
    { intros p Hin.
      exact (oid_not_in_id_to_seq_not_in_list q oid Hvalid Hfind p Hin). }
    rewrite filter_and_shift_not_found.
    + simpl. split.
      * symmetry. apply rev_map_add_0.
      * split; reflexivity.
    + intros p Hin.
      apply in_rev in Hin.
      apply (Hnot p). exact Hin.
Qed.
