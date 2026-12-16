From Coq Require Import ZArith List Lia.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.

Import ListNotations.

Module F := FMapFacts.WFacts_fun Z_as_OT SizeAugmentedQueue.OrderMap.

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

Lemma tree_oid_at_inj : forall t seq oid1 oid2,
  tree_oid_at t seq oid1 = true ->
  tree_oid_at t seq oid2 = true ->
  oid1 = oid2.
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros seq oid1 oid2 H1 H2.
  - simpl in H1. discriminate.
  - simpl in H1, H2.
    destruct (Z.eqb seq k) eqn:Ek.
    + apply Z.eqb_eq in H1. apply Z.eqb_eq in H2. subst. reflexivity.
    + destruct (Z.ltb seq k).
      * eapply IHl; eauto.
      * eapply IHr; eauto.
Qed.

Definition ValidQueue (q : queue_t) : Prop :=
  BST q.(q_tree) /\
  valid_sizes q.(q_tree) /\
  ForallTree (fun k' _ _ => (k' < q.(next_seq))%Z) q.(q_tree) /\
  (* id_to_seq correctly reflects the tree: oid maps to seq iff tree has node(seq, oid) *)
  (forall oid seq,
    SizeAugmentedQueue.OrderMap.find oid q.(id_to_seq) = Some seq <->
    tree_oid_at q.(q_tree) seq oid = true).

Theorem empty_queue_valid : ValidQueue SizeAugmentedQueue.empty.
Proof.
  unfold ValidQueue, SizeAugmentedQueue.empty. simpl.
  split; [exact I|].
  split; [exact I|].
  split; [constructor|].
  intros oid seq. rewrite F.empty_o.
  split; intro H; discriminate H.
Qed.

Lemma ForallTree_make_node : forall P k o s l r,
  ForallTree P (make_node k o s l r) <-> P k o s /\ ForallTree P l /\ ForallTree P r.
Proof.
  intros P k o s l r. unfold make_node. split.
  - intro H. inversion H; subst. repeat split; auto.
  - intros [Hp [Hl Hr]]. constructor; auto.
Qed.

Lemma ForallTree_Node_iff : forall P h k o s ss l r,
  ForallTree P (Node h k o s ss l r) <-> P k o s /\ ForallTree P l /\ ForallTree P r.
Proof.
  intros. split.
  - intro H. inversion H; subst. repeat split; auto.
  - intros [Hp [Hl Hr]]. constructor; auto.
Qed.

Lemma ForallTree_balance : forall P k o s l r,
  ForallTree P (balance k o s l r) <-> P k o s /\ ForallTree P l /\ ForallTree P r.
Proof.
  intros P k o s l r. unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [| hl kl oidl szl sum_szl ll lr].
    + apply ForallTree_make_node.
    + destruct (Z.geb (height ll) (height lr)).
      * repeat rewrite ForallTree_make_node, ?ForallTree_Node_iff. tauto.
      * destruct lr as [| hlr klr oidlr szlr sum_szlr lrl lrr].
        -- apply ForallTree_make_node.
        -- repeat rewrite ForallTree_make_node, ?ForallTree_Node_iff. tauto.
  - destruct (Z.gtb (height r) (height l + 2)).
    + destruct r as [| hr kr oidr szr sum_szr rl rr].
      * apply ForallTree_make_node.
      * destruct (Z.geb (height rr) (height rl)).
        -- repeat rewrite ForallTree_make_node, ?ForallTree_Node_iff. tauto.
        -- destruct rl as [| hrl krl oidrl szrl sum_szrl rll rlr].
           ++ apply ForallTree_make_node.
           ++ repeat rewrite ForallTree_make_node, ?ForallTree_Node_iff. tauto.
    + apply ForallTree_make_node.
Qed.

Lemma ForallTree_insert : forall P seq oid sz t,
  (forall k o s1 s2, P k o s1 <-> P k o s2) ->
  P seq oid sz -> ForallTree P t -> ForallTree P (insert_tree t seq oid sz).
Proof.
  intros P seq oid sz t Hsz_indep Hp Ht.
  induction t as [| h k o s ss l IHl r IHr].
  - simpl. apply ForallTree_make_node. repeat split; auto; constructor.
  - simpl. inversion Ht; subst.
    destruct (seq <? k)%Z.
    + apply ForallTree_balance. split; [auto | split; [apply IHl; auto | auto]].
    + destruct (seq >? k)%Z.
      * apply ForallTree_balance. split; [auto | split; [auto | apply IHr; auto]].
      * apply ForallTree_make_node. repeat split; auto.
        apply Hsz_indep with (s1:=s). auto.
Qed.

Lemma ForallTree_update_size_tree : forall P seq rq t,
  (forall k o s1 s2, P k o s1 <-> P k o s2) ->
  ForallTree P t -> ForallTree P (update_size_tree t seq rq).
Proof.
  intros P seq rq t Hsz_indep Ht.
  induction t as [| h k o s ss l IHl r IHr].
  - simpl. constructor.
  - simpl. inversion Ht; subst.
    destruct (seq <? k)%Z.
    + apply ForallTree_balance. split; [auto | split; [apply IHl; auto | auto]].
    + destruct (seq >? k)%Z.
      * apply ForallTree_balance. split; [auto | split; [auto | apply IHr; auto]].
      * apply ForallTree_make_node. repeat split; auto.
        apply Hsz_indep with (s1:=s). auto.
Qed.

Lemma ForallTree_Node_inv : forall P h k o s ss l r,
  ForallTree P (Node h k o s ss l r) ->
  P k o s /\ ForallTree P l /\ ForallTree P r.
Proof.
  intros P h k o s ss l r H.
  inversion H; subst. repeat split; auto.
Qed.

Lemma ForallTree_impl : forall t P Q,
  ForallTree P t ->
  (forall k' oid' sz', P k' oid' sz' -> Q k' oid' sz') ->
  ForallTree Q t.
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros P Q Hforall Himpl.
  - constructor.
  - apply ForallTree_Node_inv in Hforall. destruct Hforall as [HP [Hl Hr]].
    apply ForallTree_Node_iff. split; [| split].
    + apply Himpl; exact HP.
    + apply IHl with (P:=P); auto.
    + apply IHr with (P:=P); auto.
Qed.

Lemma ForallTree_min_node : forall P t k o s,
  ForallTree P t -> min_node t = (k, o, s) -> t <> Leaf -> P k o s.
Proof.
  intros P t. induction t as [| h k' o' s' ss l IHl r IHr]; intros k o s Hforall Hmin Hnot_leaf.
  - congruence.
  - apply ForallTree_Node_inv in Hforall. destruct Hforall as [HP [Hl0 Hr0]].
    destruct l.
    + cbn [min_node] in Hmin. inversion Hmin; subst. exact HP.
    + cbn [min_node] in Hmin. eapply IHl; eauto. discriminate.
Qed.

Lemma ForallTree_remove_min : forall P t,
  ForallTree P t -> ForallTree P (remove_min t).
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros Ht.
  - simpl. constructor.
  - simpl. apply ForallTree_Node_inv in Ht. destruct Ht as [HP [Hl0 Hr0]].
    destruct l.
    + exact Hr0.
    + apply ForallTree_balance. repeat split; auto.
Qed.

Lemma ForallTree_delete_tree : forall P seq t,
  ForallTree P t -> ForallTree P (delete_tree t seq).
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros Ht.
  - simpl. constructor.
  - simpl. apply ForallTree_Node_inv in Ht. destruct Ht as [HP [Hl0 Hr0]].
    destruct (seq <? k)%Z.
    + apply ForallTree_balance. repeat split; auto.
    + destruct (seq >? k)%Z.
      * apply ForallTree_balance. repeat split; auto.
      * destruct l as [| hl kl ol sl ssl ll rl].
        -- destruct r as [| hr kr or sr ssr lr rr].
           ++ constructor.
           ++ exact Hr0.
        -- destruct r as [| hr kr or sr ssr lr rr].
           ++ exact Hl0.
           ++ destruct (min_node (Node hr kr or sr ssr lr rr)) as [[min_k min_o] min_s] eqn:Hmin.
              apply ForallTree_balance. repeat split.
              ** eapply ForallTree_min_node; eauto. discriminate.
              ** exact Hl0.
              ** apply ForallTree_remove_min. exact Hr0.
Qed.

Lemma BST_make_node : forall k o s l r,
  BST (make_node k o s l r) <->
  ForallTree (fun k' _ _ => (k' < k)%Z) l /\
  ForallTree (fun k' _ _ => (k' > k)%Z) r /\
  BST l /\ BST r.
Proof.
  intros k o s l r. unfold make_node. simpl. reflexivity.
Qed.

Lemma BST_balance : forall k o s l r,
  BST l -> BST r ->
  ForallTree (fun k' _ _ => (k' < k)%Z) l ->
  ForallTree (fun k' _ _ => (k' > k)%Z) r ->
  BST (balance k o s l r).
Proof.
  intros k o s l r Hl Hr Hfl Hfr. unfold balance.
  destruct (Z.gtb (height l) (height r + 2)) eqn:Hgt.
  - revert Hgt. destruct l as [| hl kl koid ksz kss ll lr]; intros Hgt.
    + apply BST_make_node. repeat split; auto.
    + cbn [BST] in Hl. destruct Hl as [Hf_ll [Hf_lr [Hbst_ll Hbst_lr]]].
      apply ForallTree_Node_inv in Hfl. destruct Hfl as [Hkl [Hfll Hflr]].
      destruct (Z.geb (height ll) (height lr)) eqn:Hgeb.
      * cbn. cbn [BST]. split; [| split; [| split]].
        -- exact Hf_ll.
        -- apply ForallTree_make_node. split; [| split].
           ++ lia.
           ++ exact Hf_lr.
           ++ apply ForallTree_impl with (P := fun k' _ _ => (k' > k)%Z); [ exact Hfr | intros k' o' s' H; lia ].
        -- exact Hbst_ll.
        -- cbn [BST]. split; [| split; [| split]].
           ++ exact Hflr.
           ++ exact Hfr.
           ++ exact Hbst_lr.
           ++ exact Hr.
      * cbn. destruct lr as [| hlr klr kroid krsz krss lrl lrr].
        -- apply BST_make_node. split; [ | split; [ exact Hfr | split; [ | exact Hr ] ] ].
           ++ apply ForallTree_Node; [ exact Hkl | exact Hfll | exact Hflr ].
           ++ cbn [BST]. split; [ exact Hf_ll | split; [ exact Hf_lr | split; [ exact Hbst_ll | exact Hbst_lr ] ] ].
        -- cbn [BST] in Hbst_lr. destruct Hbst_lr as [Hf_lrl [Hf_lrr [Hbst_lrl Hbst_lrr]]].
           apply ForallTree_Node_inv in Hflr. destruct Hflr as [Hklr [Hflrl Hflrr]].
           apply ForallTree_Node_inv in Hf_lr. destruct Hf_lr as [Hklr_gt [Hf_lrl_gt Hf_lrr_gt]].
           cbn [BST]. split; [| split; [| split]].
           ++ apply ForallTree_make_node. split; [| split].
              ** lia.
              ** apply ForallTree_impl with (P := fun k' _ _ => (k' < kl)%Z); [ exact Hf_ll | intros k' o' s' H; lia ].
              ** exact Hf_lrl.
           ++ apply ForallTree_make_node. split; [| split].
              ** lia.
              ** exact Hf_lrr.
              ** apply ForallTree_impl with (P := fun k' _ _ => (k' > k)%Z); [ exact Hfr | intros k' o' s' H; lia ].
           ++ cbn [BST]. split; [| split; [| split]].
              ** exact Hf_ll.
              ** exact Hf_lrl_gt.
              ** exact Hbst_ll.
              ** exact Hbst_lrl.
           ++ cbn [BST]. split; [| split; [| split]].
              ** exact Hflrr.
              ** exact Hfr.
              ** exact Hbst_lrr.
              ** exact Hr.
  - destruct (Z.gtb (height r) (height l + 2)) eqn:Hgtr.
    + revert Hgtr. destruct r as [| hr kr koid krsz krss rl rr]; intros Hgtr.
      * apply BST_make_node. repeat split; auto.
      * cbn [BST] in Hr. destruct Hr as [Hf_rl [Hf_rr [Hbst_rl Hbst_rr]]].
        apply ForallTree_Node_inv in Hfr. destruct Hfr as [Hkr [Hfrl Hfrr]].
        destruct (Z.geb (height rr) (height rl)) eqn:Hgebr.
        -- cbn. cbn [BST]. split; [| split; [| split]].
           ++ apply ForallTree_make_node. split; [| split].
              ** lia.
              ** apply ForallTree_impl with (P := fun k' _ _ => (k' < k)%Z); [ exact Hfl | intros k' o' s' H; lia ].
              ** exact Hf_rl.
           ++ exact Hf_rr.
           ++ cbn [BST]. split; [| split; [| split]].
              ** exact Hfl.
              ** apply ForallTree_impl with (P := fun k' _ _ => (k' > k)%Z); [ exact Hfrl | intros k' me s' H; lia ].
              ** exact Hl.
              ** exact Hbst_rl.
           ++ exact Hbst_rr.
        -- cbn. destruct rl as [| hrl krl rloid rlsz rlss rll rlr].
           ++ apply BST_make_node. split; [ exact Hfl | split; [ | split; [ exact Hl | ] ] ].
              ** apply ForallTree_Node; [ exact Hkr | exact Hfrl | exact Hfrr ].
              ** cbn [BST]. split; [ exact Hf_rl | split; [ exact Hf_rr | split; [ exact Hbst_rl | exact Hbst_rr ] ] ].
           ++ cbn [BST] in Hbst_rl. destruct Hbst_rl as [Hf_rll [Hf_rlr [Hbst_rll Hbst_rlr]]].
              apply ForallTree_Node_inv in Hfrl. destruct Hfrl as [Hkrl [Hfrll Hfrlr]].
              apply ForallTree_Node_inv in Hf_rl. destruct Hf_rl as [Hkrl_lt [Hf_rll_lt Hf_rlr_lt]].
              cbn [BST]. split; [| split; [| split]].
              ** apply ForallTree_make_node. split; [| split].
                 --- lia.
                 --- apply ForallTree_impl with (P := fun k' _ _ => (k' < k)%Z); [ exact Hfl | intros k' o' s' H; lia ].
                 --- exact Hf_rll.
              ** apply ForallTree_make_node. split; [| split].
                 --- lia.
                 --- exact Hf_rlr.
                 --- apply ForallTree_impl with (P := fun k' _ _ => (k' > kr)%Z); [ exact Hf_rr | intros k' o' s' H; lia ].
              ** cbn [BST]. repeat split; auto.
              ** cbn [BST]. repeat split; auto.
    + apply BST_make_node. repeat split; auto.
Qed.

Lemma BST_insert_tree : forall t seq oid sz,
  BST t -> ForallTree (fun k' _ _ => (k' < seq)%Z) t -> BST (insert_tree t seq oid sz).
Proof.
  intros t seq oid sz.
  induction t as [| h k o s ss l IHl r IHr]; intros Hbst Hforall.
  - simpl. unfold BST. simpl. split; [ constructor | split; [ constructor | split; [ exact I | exact I ] ] ].
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    apply ForallTree_Node_inv in Hforall. destruct Hforall as [Hseq [Hforall_l Hforall_r]].
    cbn [insert_tree].
    destruct (seq <? k)%Z eqn:Hlt.
    + apply BST_balance.
      * apply IHl; auto.
      * exact Hr.
      * apply ForallTree_insert; [ intros ? ? ? ?; reflexivity | apply Z.ltb_lt in Hlt; exact Hlt | exact Hfl ].
      * exact Hfr.
    + destruct (seq >? k)%Z eqn:Hgt.
      * apply BST_balance.
        -- exact Hl.
        -- apply IHr; auto.
        -- exact Hfl.
        -- apply ForallTree_insert; [ intros ? ? ? ?; reflexivity | apply Z.gtb_gt in Hgt; exact Hgt | exact Hfr ].
      * cbn [BST]. split; [ exact Hfl | split; [ exact Hfr | split; [ exact Hl | exact Hr ] ] ].
Qed.

Lemma BST_update_size_tree : forall t seq rq,
  BST t -> BST (update_size_tree t seq rq).
Proof.
  intros t seq rq.
  induction t as [| h k o s ss l IHl r IHr]; intros Hbst.
  - simpl. exact I.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    cbn [update_size_tree].
    destruct (seq <? k)%Z eqn:Hlt.
    + apply BST_balance.
      * apply IHl; auto.
      * exact Hr.
      * apply ForallTree_update_size_tree; [ intros ? ? ? ?; reflexivity | exact Hfl ].
      * exact Hfr.
    + destruct (seq >? k)%Z eqn:Hgt.
      * apply BST_balance.
        -- exact Hl.
        -- apply IHr; auto.
        -- exact Hfl.
        -- apply ForallTree_update_size_tree; [ intros ? ? ? ?; reflexivity | exact Hfr ].
      * apply BST_make_node. split; [| split; [| split]]; auto.
Qed.

Lemma min_node_gt : forall t k min_k min_o min_s,
  ForallTree (fun k' _ _ => (k' > k)%Z) t ->
  min_node t = (min_k, min_o, min_s) ->
  t <> Leaf ->
  (min_k > k)%Z.
Proof.
  induction t as [| h k' o' s' ss l IHl r IHr]; intros k min_k min_o min_s Hforall Hmin Hnot_leaf.
  - congruence.
  - apply ForallTree_Node_inv in Hforall. destruct Hforall as [HP [Hl0 Hr0]].
    destruct l.
    + cbn [min_node] in Hmin. inversion Hmin; subst. exact HP.
    + cbn [min_node] in Hmin. eapply IHl; eauto. discriminate.
Qed.

Lemma ForallTree_remove_min_gt : forall t min_k min_o min_s,
  BST t ->
  min_node t = (min_k, min_o, min_s) ->
  t <> Leaf ->
  ForallTree (fun k'' _ _ => (k'' > min_k)%Z) (remove_min t).
Proof.
  induction t as [| h k' o' s' ss l IHl r IHr]; intros min_k min_o min_s Hbst Hmin Hnot_leaf.
  - congruence.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    cbn [remove_min].
    destruct l as [| hl kl ol sl ssl ll lr] eqn:Hl_eq.
    + cbn [min_node] in Hmin. inversion Hmin; subst. exact Hfr.
    + cbn [min_node] in Hmin.
      assert (Hl_not_leaf : Node hl kl ol sl ssl ll lr <> Leaf) by discriminate.
      assert (Hmin_gt : (k' > min_k)%Z).
      { assert (Hmin_lt : (min_k < k')%Z).
        { eapply (ForallTree_min_node (fun k'' _ _ => (k'' < k')%Z)); [ exact Hfl | exact Hmin | exact Hl_not_leaf ]. }
        lia. }
      apply ForallTree_balance. split; [ exact Hmin_gt | split ].
      * apply IHl with (min_o:=min_o) (min_s:=min_s); auto.
      * apply ForallTree_impl with (P := fun k'' _ _ => (k'' > k')%Z); [ exact Hfr | intros k'' o'' s'' H; lia ].
Qed.

Lemma BST_remove_min : forall t,
  BST t -> BST (remove_min t).
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros Hbst.
  - simpl. exact I.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    cbn [remove_min].
    destruct l as [| hl kl ol sl ssl ll lr].
    + exact Hr.
    + apply BST_balance.
      * apply IHl. exact Hl.
      * exact Hr.
      * apply ForallTree_remove_min. exact Hfl.
      * exact Hfr.
Qed.

Lemma BST_delete_tree : forall t seq,
  BST t -> BST (delete_tree t seq).
Proof.
  intros t seq Hbst.
  induction t as [| h k o s ss l IHl r IHr].
  - simpl. exact I.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    cbn [delete_tree].
    destruct (seq <? k)%Z eqn:Hlt.
    + apply BST_balance.
      * apply IHl; auto.
      * exact Hr.
      * apply ForallTree_delete_tree; auto.
      * exact Hfr.
    + destruct (seq >? k)%Z eqn:Hgt.
      * apply BST_balance.
        -- exact Hl.
        -- apply IHr; auto.
        -- exact Hfl.
        -- apply ForallTree_delete_tree; auto.
      * destruct l as [| hl kl ol sl ssl ll lr], r as [| hr kr or sr ssr rl rr].
        -- simpl. exact I.
        -- simpl. exact Hr.
        -- simpl. exact Hl.
        -- destruct (min_node (Node hr kr or sr ssr rl rr)) as [[min_k min_o] min_s] eqn:Hmin.
           apply BST_balance.
           ++ cbn [BST] in Hl. exact Hl.
           ++ apply BST_remove_min. cbn [BST] in Hr. exact Hr.
           ++ apply ForallTree_impl with (P := fun k' _ _ => (k' < k)%Z); [ exact Hfl | intros k' o' s' H; assert (Hmin_gt : (min_k > k)%Z) by (eapply min_node_gt; eauto; discriminate); lia ].
           ++ eapply ForallTree_remove_min_gt; eauto. discriminate.
Qed.

Lemma tree_oid_at_make_node : forall k o s l r seq oid,
  tree_oid_at (make_node k o s l r) seq oid =
  if Z.eqb seq k then Z.eqb o oid
  else if Z.ltb seq k then tree_oid_at l seq oid
  else tree_oid_at r seq oid.
Proof.
  intros k o s l r seq oid. unfold make_node. simpl. reflexivity.
Qed.

Ltac solve_tree_oid :=
  repeat match goal with
  | H: (_ =? _)%Z = true |- _ => apply Z.eqb_eq in H
  | H: (_ =? _)%Z = false |- _ => apply Z.eqb_neq in H
  | H: (_ <? _)%Z = true |- _ => apply Z.ltb_lt in H
  | H: (_ <? _)%Z = false |- _ => apply Z.ltb_ge in H
  end; subst; auto; try reflexivity; try lia.

Lemma tree_oid_at_balance : forall k o s l r seq oid,
  BST l -> BST r ->
  ForallTree (fun k' _ _ => (k' < k)%Z) l ->
  ForallTree (fun k' _ _ => (k' > k)%Z) r ->
  tree_oid_at (balance k o s l r) seq oid = tree_oid_at (make_node k o s l r) seq oid.
Proof.
  intros k o s l r seq oid Hl Hr Hfl Hfr. unfold balance.
  destruct (Z.gtb (height l) (height r + 2)).
  - destruct l as [| hl kl koid ksz kss ll lr].
    + reflexivity.
    + cbn [BST] in Hl. destruct Hl as [_ [Hflr _]].
      apply ForallTree_Node_inv in Hfl. destruct Hfl as [Hkl_lt [Hfll_lt Hflr_lt]].
      destruct (Z.geb (height ll) (height lr)).
      * repeat rewrite tree_oid_at_make_node. simpl.
        destruct (Z.ltb_spec kl k); [| lia ].
        destruct (Z.eqb_spec seq kl); destruct (Z.ltb_spec seq kl);
        destruct (Z.eqb_spec seq k); destruct (Z.ltb_spec seq k); auto; try reflexivity; try lia.
      * destruct lr as [| hlr klr kroid krsz krss lrl lrr].
        -- reflexivity.
        -- apply ForallTree_Node_inv in Hflr. destruct Hflr as [Hklr_gt _].
           apply ForallTree_Node_inv in Hflr_lt. destruct Hflr_lt as [Hklr_lt _].
           repeat rewrite tree_oid_at_make_node. simpl.
           destruct (Z.ltb_spec klr k); [| lia ].
           destruct (Z.ltb_spec kl klr); [| lia ].
           destruct (Z.eqb_spec seq klr); destruct (Z.ltb_spec seq klr);
           destruct (Z.eqb_spec seq kl); destruct (Z.ltb_spec seq kl);
           destruct (Z.eqb_spec seq k); destruct (Z.ltb_spec seq k); auto; try reflexivity; try lia.
  - destruct (Z.gtb (height r) (height l + 2)).
    + destruct r as [| hr kr koid krsz krss rl rr].
      * reflexivity.
      * cbn [BST] in Hr. destruct Hr as [Hfrl _].
        apply ForallTree_Node_inv in Hfr. destruct Hfr as [Hkr_gt [Hfrl_gt Hfrr_gt]].
        destruct (Z.geb (height rr) (height rl)).
        -- repeat rewrite tree_oid_at_make_node. simpl.
           destruct (Z.ltb_spec k kr); [| lia ].
           destruct (Z.eqb_spec seq kr); destruct (Z.ltb_spec seq kr);
           destruct (Z.eqb_spec seq k); destruct (Z.ltb_spec seq k); auto; try reflexivity; try lia.
        -- destruct rl as [| hrl krl krloid krlsz krlss rll rlr].
           ++ reflexivity.
           ++ apply ForallTree_Node_inv in Hfrl. destruct Hfrl as [Hkrl_lt _].
              apply ForallTree_Node_inv in Hfrl_gt. destruct Hfrl_gt as [Hkrl_gt _].
              repeat rewrite tree_oid_at_make_node. simpl.
              destruct (Z.ltb_spec k krl); [| lia ].
              destruct (Z.ltb_spec krl kr); [| lia ].
              destruct (Z.ltb_spec seq krl); destruct (Z.eqb_spec seq krl);
              destruct (Z.eqb_spec seq kr); destruct (Z.ltb_spec seq kr);
              destruct (Z.eqb_spec seq k); destruct (Z.ltb_spec seq k); auto; try reflexivity; try lia.
    + reflexivity.
Qed.

Lemma tree_oid_at_insert_tree : forall t seq oid sz seq' oid',
  BST t ->
  ForallTree (fun k' _ _ => (k' < seq)%Z) t ->
  tree_oid_at (insert_tree t seq oid sz) seq' oid' =
  if Z.eqb seq' seq then Z.eqb oid oid'
  else tree_oid_at t seq' oid'.
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros seq oid sz seq' oid' Hbst Hforall.
  - simpl. unfold make_node. simpl.
    destruct (Z.eqb seq' seq) eqn:E.
    + reflexivity.
    + destruct (Z.ltb seq' seq); reflexivity.
  - simpl. cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    inversion Hforall; subst.
    assert (Hseq_gt: (seq > k)%Z) by lia.
    assert (Elt: (seq <? k)%Z = false) by (apply Z.ltb_ge; lia).
    assert (Egt: (seq >? k)%Z = true) by (apply Z.gtb_gt; lia).
    rewrite Elt, Egt.
    rewrite tree_oid_at_balance.
    + rewrite tree_oid_at_make_node.
      rewrite IHr by auto.
      destruct (Z.eqb seq' k) eqn:Ek.
      * apply Z.eqb_eq in Ek. subst.
        assert (Eseq: (k =? seq)%Z = false) by (apply Z.eqb_neq; lia).
        rewrite Eseq. reflexivity.
      * destruct (Z.ltb seq' k) eqn:Lk.
        -- assert (Eseq: (seq' =? seq)%Z = false).
           { apply Z.eqb_neq. apply Z.ltb_lt in Lk. lia. }
           rewrite Eseq. reflexivity.
        -- reflexivity.
    + exact Hl.
    + apply BST_insert_tree; auto.
    + exact Hfl.
    + apply ForallTree_insert with (P := fun k' _ _ => (k' > k)%Z).
      * intros. reflexivity.
      * lia.
      * exact Hfr.
Qed.

Lemma tree_oid_at_update_size_tree : forall t seq rq seq' oid',
  BST t ->
  tree_oid_at (update_size_tree t seq rq) seq' oid' = tree_oid_at t seq' oid'.
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros seq rq seq' oid' Hbst.
  - simpl. reflexivity.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    simpl.
    destruct (seq <? k)%Z.
    + rewrite tree_oid_at_balance; [| apply BST_update_size_tree; exact Hl | exact Hr | apply ForallTree_update_size_tree with (P := fun k' _ _ => (k' < k)%Z); [ intros; reflexivity | exact Hfl ] | exact Hfr ].
      rewrite tree_oid_at_make_node.
      simpl. rewrite IHl; auto.
    + destruct (seq >? k)%Z.
      * rewrite tree_oid_at_balance; [| exact Hl | apply BST_update_size_tree; exact Hr | exact Hfl | apply ForallTree_update_size_tree with (P := fun k' _ _ => (k' > k)%Z); [ intros; reflexivity | exact Hfr ] ].
        rewrite tree_oid_at_make_node.
        simpl. rewrite IHr; auto.
      * rewrite tree_oid_at_make_node. simpl. reflexivity.
Qed.

Lemma tree_oid_at_min_node : forall r min_k min_o min_s seq' oid',
  BST r ->
  min_node r = (min_k, min_o, min_s) ->
  r <> Leaf ->
  tree_oid_at (remove_min r) seq' oid' =
  if Z.eqb seq' min_k then false else tree_oid_at r seq' oid'.
Proof.
  induction r as [| h k o s ss l IHl r IHr]; intros min_k min_o min_s seq' oid' Hbst Hmin Hnot_leaf.
  - congruence.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    simpl in Hmin.
    destruct l eqn:Hl_eq.
    + inversion Hmin; subst.
      simpl remove_min.
      cbn [tree_oid_at].
      destruct (Z.eqb seq' min_k) eqn:E.
      * apply Z.eqb_eq in E. subst seq'.
        assert (Hr_not: tree_oid_at r min_k oid' = false).
        { clear -Hfr. induction r as [| hr kr or sr ssr rl IHrl rr IHrr]; simpl; auto.
          inversion Hfr; subst.
          destruct (Z.eqb min_k kr) eqn:Ekr.
          - apply Z.eqb_eq in Ekr. lia.
          - destruct (Z.ltb min_k kr) eqn:Lkr.
            + apply IHrl; auto.
            + apply IHrr; auto. }
        exact Hr_not.
      * destruct (Z.ltb seq' min_k) eqn:L.
        -- assert (Hr_not: tree_oid_at r seq' oid' = false).
           { clear -Hfr L. apply Z.ltb_lt in L. induction r as [| hr kr or sr ssr rl IHrl rr IHrr]; simpl; auto.
             inversion Hfr; subst.
             destruct (Z.eqb seq' kr) eqn:Ekr.
             - apply Z.eqb_eq in Ekr. lia.
             - destruct (Z.ltb seq' kr) eqn:Lkr.
               + apply IHrl; auto.
               + apply IHrr; auto. }
           exact Hr_not.
        -- reflexivity.
    + change (remove_min (Node h k o s ss (Node h0 key oid sz sum_sz t1 t2) r)) with (balance k o s (remove_min (Node h0 key oid sz sum_sz t1 t2)) r).
      rewrite tree_oid_at_balance; [| apply BST_remove_min; exact Hl | exact Hr | apply ForallTree_remove_min; exact Hfl | exact Hfr ].
      rewrite tree_oid_at_make_node. simpl.
      rewrite IHl with (min_k:=min_k) (min_o:=min_o) (min_s:=min_s); auto; try discriminate.
      destruct (Z.eqb seq' k) eqn:Ek.
      * destruct (Z.eqb seq' min_k) eqn:Emin.
        -- assert (Hlt: (min_k < k)%Z) by (eapply (ForallTree_min_node (fun k' _ _ => (k' < k)%Z)); [ exact Hfl | exact Hmin | discriminate ]).
           apply Z.eqb_eq in Ek; apply Z.eqb_eq in Emin; subst.
           exfalso; lia.
        -- reflexivity.
      * destruct (Z.ltb seq' k) eqn:Lk.
        -- reflexivity.
        -- destruct (Z.eqb seq' min_k) eqn:Emin.
           ++ assert (Hlt: (min_k < k)%Z) by (eapply (ForallTree_min_node (fun k' _ _ => (k' < k)%Z)); [ exact Hfl | exact Hmin | discriminate ]).
              apply Z.eqb_eq in Emin. subst.
              apply Z.ltb_lt in Hlt. congruence.
           ++ reflexivity.
Qed.

Lemma tree_oid_at_gt : forall t seq' oid' k,
  ForallTree (fun k' _ _ => (k' > k)%Z) t ->
  (seq' <= k)%Z ->
  tree_oid_at t seq' oid' = false.
Proof.
  induction t as [| h k' o' s' ss' l IHl r IHr]; intros seq' oid' k Hforall Hle.
  - simpl. reflexivity.
  - apply ForallTree_Node_inv in Hforall. destruct Hforall as [Hgt [Hfl Hfr]].
    simpl tree_oid_at.
    destruct (Z.eqb seq' k') eqn:E.
    + apply Z.eqb_eq in E. subst seq'. lia.
    + destruct (Z.ltb seq' k') eqn:L.
      * apply IHl with (k:=k); auto.
      * apply Z.ltb_ge in L. lia.
Qed.

Lemma tree_oid_at_lt : forall t seq' oid' k,
  ForallTree (fun k' _ _ => (k' < k)%Z) t ->
  (seq' >= k)%Z ->
  tree_oid_at t seq' oid' = false.
Proof.
  induction t as [| h k' o' s' ss' l IHl r IHr]; intros seq' oid' k Hforall Hge.
  - simpl. reflexivity.
  - apply ForallTree_Node_inv in Hforall. destruct Hforall as [Hlt [Hfl Hfr]].
    simpl tree_oid_at.
    destruct (Z.eqb seq' k') eqn:E.
    + apply Z.eqb_eq in E. subst seq'. lia.
    + destruct (Z.ltb seq' k') eqn:L.
      * apply Z.ltb_lt in L. lia.
      * apply IHr with (k:=k); auto.
Qed.

Lemma tree_oid_at_min_node_find : forall r min_k min_o min_s oid',
  BST r ->
  min_node r = (min_k, min_o, min_s) ->
  r <> Leaf ->
  tree_oid_at r min_k oid' = Z.eqb min_o oid'.
Proof.
  induction r as [| h k o s ss l IHl r IHr]; intros min_k min_o min_s oid' Hbst Hmin Hnot_leaf.
  - congruence.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    simpl in Hmin. destruct l eqn:Hl_eq.
    + inversion Hmin; subst. simpl tree_oid_at.
      rewrite Z.eqb_refl. reflexivity.
    + cbn [tree_oid_at].
      assert (Hlt: (min_k < k)%Z) by (eapply (ForallTree_min_node (fun k' _ _ => (k' < k)%Z)); [ exact Hfl | exact Hmin | discriminate ]).
      assert (Ek: (min_k =? k)%Z = false) by (apply Z.eqb_neq; lia).
      assert (Lk: (min_k <? k)%Z = true) by (apply Z.ltb_lt; lia).
      rewrite Ek, Lk.
      apply IHl with (min_o:=min_o) (min_s:=min_s); auto; try discriminate.
Qed.

Lemma tree_oid_at_delete_tree : forall t seq seq' oid',
  BST t ->
  tree_oid_at (delete_tree t seq) seq' oid' =
  if Z.eqb seq' seq then false else tree_oid_at t seq' oid'.
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros seq seq' oid' Hbst.
  - simpl. destruct (Z.eqb seq' seq); reflexivity.
  - cbn [BST] in Hbst. destruct Hbst as [Hfl [Hfr [Hl Hr]]].
    simpl.
    destruct (seq <? k)%Z eqn:Hlt.
    + rewrite tree_oid_at_balance; [| apply BST_delete_tree; exact Hl | exact Hr | apply ForallTree_delete_tree; exact Hfl | exact Hfr ].
      rewrite tree_oid_at_make_node. simpl.
      rewrite IHl; auto.
      destruct (Z.eqb seq' k) eqn:Ek.
      * apply Z.eqb_eq in Ek. subst.
        apply Z.ltb_lt in Hlt.
        assert (E: (k =? seq)%Z = false) by (apply Z.eqb_neq; lia).
        rewrite E. reflexivity.
      * destruct (Z.ltb seq' k) eqn:Lk.
        -- reflexivity.
        -- destruct (Z.eqb seq' seq) eqn:E.
           ++ apply Z.eqb_eq in E. subst. apply Z.ltb_lt in Hlt. apply Z.ltb_ge in Lk. lia.
           ++ reflexivity.
    + destruct (Z.gtb_spec seq k).
      * rewrite tree_oid_at_balance; [| exact Hl | apply BST_delete_tree; exact Hr | exact Hfl | apply ForallTree_delete_tree; exact Hfr ].
        rewrite tree_oid_at_make_node. simpl.
        rewrite IHr; auto.
        destruct (Z.eqb seq' k) eqn:Ek.
        -- apply Z.eqb_eq in Ek. subst.
           assert (E: (k =? seq)%Z = false) by (apply Z.eqb_neq; lia).
           rewrite E. reflexivity.
        -- destruct (Z.ltb seq' k) eqn:Lk.
           ++ destruct (Z.eqb seq' seq) eqn:E.
              ** apply Z.eqb_eq in E. subst. apply Z.ltb_lt in Lk. lia.
              ** reflexivity.
           ++ reflexivity.
      * apply Z.ltb_ge in Hlt. assert (Heq: seq = k) by lia. subst seq.
        destruct l as [| hl kl ol sl ssl ll rl] eqn:Hl_eq, r as [| hr kr or sr ssr lr rr] eqn:Hr_eq.
        -- simpl. destruct (Z.eqb seq' k) eqn:Ek.
           ++ apply Z.eqb_eq in Ek. subst. reflexivity.
           ++ destruct (Z.ltb seq' k); reflexivity.
        -- simpl delete_tree.
           destruct (Z.eqb seq' k) eqn:Ek.
           ++ apply Z.eqb_eq in Ek. subst seq'.
              apply tree_oid_at_gt with (k:=k); auto; lia.
           ++ destruct (Z.ltb seq' k) eqn:Lk.
              ** apply Z.ltb_lt in Lk.
                 apply tree_oid_at_gt with (k:=k); auto; lia.
              ** reflexivity.
        -- simpl delete_tree.
           destruct (Z.eqb seq' k) eqn:Ek.
           ++ apply Z.eqb_eq in Ek. subst seq'.
              apply tree_oid_at_lt with (k:=k); auto; lia.
           ++ destruct (Z.ltb seq' k) eqn:Lk.
              ** reflexivity.
              ** apply Z.ltb_ge in Lk.
                 apply tree_oid_at_lt with (k:=k); auto; lia.
        -- destruct (min_node (Node hr kr or sr ssr lr rr)) as [[min_k min_o] min_s] eqn:Hmin.
           assert (Hmin_gt: (min_k > k)%Z).
           { eapply min_node_gt; eauto. discriminate. }
           assert (Hfl_min: ForallTree (fun k' _ _ => (k' < min_k)%Z) (Node hl kl ol sl ssl ll rl)).
           { apply ForallTree_impl with (P := fun k' _ _ => (k' < k)%Z); [ exact Hfl | intros k' o' s' Hlt_k; lia ]. }
           assert (Hfr_min: ForallTree (fun k' _ _ => (k' > min_k)%Z) (remove_min (Node hr kr or sr ssr lr rr))).
           { apply ForallTree_remove_min_gt with (min_o:=min_o) (min_s:=min_s); auto; try discriminate. }
           rewrite tree_oid_at_balance; [| exact Hl | apply BST_remove_min; exact Hr | exact Hfl_min | exact Hfr_min ].
           rewrite tree_oid_at_make_node.
           destruct (Z.eqb seq' min_k) eqn:Emin.
           ++ apply Z.eqb_eq in Emin. subst min_k.
              assert (E: (seq' =? k)%Z = false) by (apply Z.eqb_neq; lia).
              assert (L: (seq' <? k)%Z = false) by (apply Z.ltb_ge; lia).
              rewrite E, L.
              rewrite tree_oid_at_min_node_find with (r:=Node hr kr or sr ssr lr rr) (min_k:=seq') (min_o:=min_o) (min_s:=min_s); [| exact Hr | exact Hmin | discriminate ].
              cbn [tree_oid_at]. reflexivity.
             ++ destruct (Z.ltb seq' min_k) eqn:Lmin.
                ** destruct (Z.eqb seq' k) eqn:Ek.
                   --- apply Z.eqb_eq in Ek. subst seq'.
                       apply tree_oid_at_lt with (k:=k); auto; lia.
                   --- destruct (Z.ltb seq' k) eqn:Lk.
                       +++ reflexivity.
                       +++ assert (Hl_false: tree_oid_at (Node hl kl ol sl ssl ll rl) seq' oid' = false).
                           { apply tree_oid_at_lt with (k:=k); [ exact Hfl | apply Z.ltb_ge in Lk; lia ]. }
                           assert (Hmin_false: tree_oid_at (remove_min (Node hr kr or sr ssr lr rr)) seq' oid' = false).
                           { apply tree_oid_at_gt with (k:=min_k); [ exact Hfr_min | apply Z.ltb_lt in Lmin; lia ]. }
                           rewrite tree_oid_at_min_node with (min_k:=min_k) (min_o:=min_o) (min_s:=min_s) in Hmin_false; auto; try discriminate.
                           assert (Emin_false: (seq' =? min_k)%Z = false) by (apply Z.ltb_lt in Lmin; apply Z.eqb_neq; lia).
                           rewrite Emin_false in Hmin_false.
                           rewrite Hl_false, Hmin_false. reflexivity.
                ** rewrite tree_oid_at_min_node with (min_k:=min_k) (min_o:=min_o) (min_s:=min_s); auto; try discriminate.
                   rewrite Emin.
                   destruct (Z.eqb seq' k) eqn:Ek.
                   --- apply Z.eqb_eq in Ek. subst seq'. lia.
                   --- destruct (Z.ltb seq' k) eqn:Lk.
                       +++ apply Z.ltb_lt in Lk. lia.
                       +++ reflexivity.
Qed.

Lemma valid_sizes_update_size_tree : forall t seq rq,
  valid_sizes t -> valid_sizes (update_size_tree t seq rq).
Proof.
  induction t as [| h k o s ss l IHl r IHr]; intros seq rq Hvalid.
  - simpl. auto.
  - simpl in Hvalid. destruct Hvalid as [Hsum [Hl Hr]].
    simpl.
    destruct (seq <? k)%Z.
    + apply balance_valid_sizes; auto.
    + destruct (seq >? k)%Z.
      * apply balance_valid_sizes; auto.
      * apply valid_sizes_make_node; auto.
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

Theorem enqueue_valid : forall (q : queue_t) (oid sz : Z),
  ValidQueue q ->
  (0 <= sz)%Z ->
  SizeAugmentedQueue.OrderMap.find oid q.(id_to_seq) = None ->
  ValidQueue (SizeAugmentedQueue.enqueue oid sz q).
Proof.
  intros q oid sz [Hbst [Hvalid [Hforall Hmap]]] Hsz Hfresh.
  unfold SizeAugmentedQueue.enqueue. simpl.
  split; [apply BST_insert_tree; auto |].
  split; [apply insert_tree_valid_sizes; auto |].
  split.
  - apply ForallTree_insert with (P := fun k' _ _ => (k' < next_seq q + 1)%Z).
    + intros. reflexivity.
    + lia.
    + apply ForallTree_impl with (P := fun k' _ _ => (k' < next_seq q)%Z); [ exact Hforall | intros k' o' s' H; lia ].
  - intros oid' seq'.
    cbn [q_tree id_to_seq SizeAugmentedQueue.enqueue].
    rewrite F.add_o.
    destruct (Z_as_OT.eq_dec oid oid') as [Heq|Hne].
    + unfold Z_as_OT.eq in Heq. subst oid'.
      split; intro H.
      * injection H as Hseq. subst seq'.
        rewrite tree_oid_at_insert_tree; auto.
        rewrite Z.eqb_refl. apply Z.eqb_refl.
      * rewrite tree_oid_at_insert_tree in H; auto.
        destruct (Z.eqb seq' (next_seq q)) eqn:Eseq.
        -- apply Z.eqb_eq in Eseq. subst seq'. reflexivity.
        -- exfalso.
           assert (Hmap_oid: tree_oid_at (q_tree q) seq' oid = false).
           { destruct (tree_oid_at (q_tree q) seq' oid) eqn:Heq; auto.
             apply Hmap in Heq. rewrite Hfresh in Heq. discriminate. }
           congruence.
    + split; intro H.
      * rewrite tree_oid_at_insert_tree; auto.
        destruct (Z.eqb seq' (next_seq q)) eqn:Eseq.
        -- apply Z.eqb_eq in Eseq. subst seq'.
           apply Hmap in H.
           assert (Hforall_k: tree_oid_at (q_tree q) (next_seq q) oid' = false).
           { destruct (tree_oid_at (q_tree q) (next_seq q) oid') eqn:Heq; auto.
             exfalso.
             assert (Hlt: (next_seq q < next_seq q)%Z).
             { clear -Hforall Heq.
               induction (q_tree q).
               - simpl in Heq. discriminate.
               - inversion Hforall; subst. simpl in Heq.
                  destruct (Z.eqb (next_seq q) key) eqn:Ek.
                 + apply Z.eqb_eq in Ek. lia.
                  + destruct (Z.ltb (next_seq q) key) eqn:Lk.
                   * apply IHt1; auto.
                   * apply IHt2; auto. }
             lia. }
           congruence.
        -- apply Hmap. exact H.
      * rewrite tree_oid_at_insert_tree in H; auto.
        destruct (Z.eqb seq' (next_seq q)) eqn:Eseq.
        -- apply Z.eqb_eq in Eseq. subst seq'.
           apply Z.eqb_eq in H. congruence.
        -- apply Hmap. exact H.
Qed.

Theorem cancel_valid : forall (q : queue_t) (oid remove_qty : Z) (is_full_remove : bool),
  ValidQueue q ->
  ValidQueue (fst (fst (SizeAugmentedQueue.cancel oid remove_qty is_full_remove q))).
Proof.
  intros q oid remove_qty is_full_remove Hvalid.
  unfold SizeAugmentedQueue.cancel.
  destruct Hvalid as [Hbst [Hsizes [Hforall Hmap]]].
  destruct (SizeAugmentedQueue.OrderMap.find oid (id_to_seq q)) as [seq|] eqn:Hfind.
  - destruct is_full_remove.
    + simpl. unfold ValidQueue. simpl.
      split; [apply BST_delete_tree; auto |].
      split; [apply valid_sizes_delete_tree; auto |].
      split; [apply ForallTree_delete_tree; auto |].
      intros oid' seq'.
        rewrite F.remove_o.
        destruct (Z_as_OT.eq_dec oid oid') as [Heq|Hne].
        -- unfold Z_as_OT.eq in Heq. subst oid'.
           split; intro H.
           ++ discriminate H.
           ++ rewrite tree_oid_at_delete_tree in H; auto.
              destruct (Z.eqb seq' seq) eqn:Eseq.
              ** discriminate H.
               ** apply Hmap in H. rewrite Hfind in H. injection H as Hseq. subst seq'. apply Z.eqb_neq in Eseq. congruence.
        -- split; intro H.
           ++ rewrite tree_oid_at_delete_tree; auto.
              destruct (Z.eqb seq' seq) eqn:Eseq.
               ** apply Z.eqb_eq in Eseq. subst seq'.
                  apply Hmap in H. apply Hmap in Hfind.
                  assert (Heq_oid: oid' = oid) by (eapply tree_oid_at_inj; eauto).
                  congruence.
              ** apply Hmap. exact H.
           ++ rewrite tree_oid_at_delete_tree in H; auto.
              destruct (Z.eqb seq' seq) eqn:Eseq.
              ** discriminate H.
              ** apply Hmap in H. exact H.
    + simpl. unfold ValidQueue. simpl.
      split; [apply BST_update_size_tree; auto |].
      split; [apply valid_sizes_update_size_tree; auto |].
      split.
      * apply ForallTree_update_size_tree with (P := fun k' _ _ => (k' < next_seq q)%Z); [ intros; reflexivity | exact Hforall ].
      * intros oid' seq'.
        rewrite tree_oid_at_update_size_tree by auto.
        exact (Hmap oid' seq').
  - simpl. unfold ValidQueue. split; auto.
Qed.

(* ======================================================== *)
(* Helper lemmas for tree_cancel_equiv                       *)
(* ======================================================== *)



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


(* ========================================================================= *)
(* Complexity & Height Guarantees: BalancedQueue (separate from ValidQueue)  *)
(* ========================================================================= *)

Local Open Scope Z_scope.

Fixpoint tree_height (tr : tree) : Z :=
  match tr with
  | Leaf => 0%Z
  | Node _ _ _ _ _ l r => (1 + Z.max (tree_height l) (tree_height r))%Z
  end.

Fixpoint valid_heights (tr : tree) : Prop :=
  match tr with
  | Leaf => True
  | Node h _ _ _ _ l r =>
      h = (1 + Z.max (tree_height l) (tree_height r))%Z /\
      valid_heights l /\ valid_heights r
  end.

Fixpoint avl_balanced (tr : tree) : Prop :=
  match tr with
  | Leaf => True
  | Node _ _ _ _ _ l r =>
      Z.abs (tree_height l - tree_height r) <= 2 /\
      avl_balanced l /\ avl_balanced r
  end.

Definition BalancedQueue (q : queue_t) : Prop :=
  valid_heights q.(q_tree) /\ avl_balanced q.(q_tree).

Lemma height_eq_tree_height : forall tr,
  valid_heights tr -> height tr = tree_height tr.
Proof.
  intros [|h k o s ss l r] Hvh; [reflexivity|].
  destruct Hvh as [-> _]. reflexivity.
Qed.

Lemma tree_height_nonneg : forall tr, 0 <= tree_height tr.
Proof.
  induction tr as [|h k o s ss l IHl r IHr]; cbn [tree_height]; [lia|].
  destruct (Z.max_spec (tree_height l) (tree_height r)) as [[_ ->]|[_ ->]]; lia.
Qed.

Lemma valid_heights_make_node : forall k o s l r,
  valid_heights l -> valid_heights r ->
  valid_heights (make_node k o s l r).
Proof.
  intros k o s l r Hl Hr.
  unfold make_node. simpl.
  rewrite (height_eq_tree_height l Hl), (height_eq_tree_height r Hr).
  repeat split; auto.
Qed.

Lemma valid_heights_balance : forall k o s l r,
  valid_heights l -> valid_heights r ->
  valid_heights (balance k o s l r).
Proof.
  intros k o s l r Hl Hr.
  unfold balance.
  destruct (height l >? height r + 2) eqn:E1.
  - destruct l as [|hl lk loid lsz lss ll lr];
      [apply valid_heights_make_node; assumption|].
    destruct Hl as [Hhl [Hll Hlr]].
    destruct (height ll >=? height lr) eqn:E2.
    + apply valid_heights_make_node; [exact Hll | apply valid_heights_make_node; assumption].
    + destruct lr as [|hlr lrk lroid lrsz lrss lrl lrr];
        [apply valid_heights_make_node; [exact (conj Hhl (conj Hll Hlr)) | exact Hr]|].
      destruct Hlr as [_ [Hlrl Hlrr]].
      apply valid_heights_make_node; apply valid_heights_make_node; assumption.
  - destruct (height r >? height l + 2) eqn:E2.
    + destruct r as [|hr rk roid rsz rss rl rr];
        [apply valid_heights_make_node; assumption|].
      destruct Hr as [Hhr [Hrl Hrr]].
      destruct (height rr >=? height rl) eqn:E3.
      * apply valid_heights_make_node; [apply valid_heights_make_node; assumption | exact Hrr].
      * destruct rl as [|hrl rlk rloid rlsz rlss rll rlr];
          [apply valid_heights_make_node; [exact Hl | exact (conj Hhr (conj Hrl Hrr))]|].
        destruct Hrl as [_ [Hrll Hrlr]].
        apply valid_heights_make_node; apply valid_heights_make_node; assumption.
    + apply valid_heights_make_node; assumption.
Qed.

Lemma valid_heights_insert_tree : forall t k o s,
  valid_heights t -> valid_heights (insert_tree t k o s).
Proof.
  induction t as [|h tk to ts tss l IHl r IHr]; intros k o s Hvh; simpl.
  - repeat split; auto.
  - destruct Hvh as [_ [Hl Hr]].
    destruct (k <? tk) eqn:E1; [apply valid_heights_balance; auto|].
    destruct (k >? tk) eqn:E2; [apply valid_heights_balance; auto|].
    apply valid_heights_make_node; assumption.
Qed.

Lemma valid_heights_update_size_tree : forall t seq rq,
  valid_heights t -> valid_heights (update_size_tree t seq rq).
Proof.
  induction t as [|h tk to ts tss l IHl r IHr]; intros seq rq Hvh; simpl; [exact I|].
  destruct Hvh as [_ [Hl Hr]].
  destruct (seq <? tk); [apply valid_heights_balance; auto|].
  destruct (seq >? tk); [apply valid_heights_balance; auto|].
  apply valid_heights_make_node; assumption.
Qed.

Lemma valid_heights_remove_min : forall t,
  valid_heights t -> valid_heights (remove_min t).
Proof.
  induction t as [|h tk to ts tss l IHl r IHr]; intros Hvh; simpl; [exact I|].
  destruct Hvh as [_ [Hl Hr]].
  destruct l; [exact Hr | apply valid_heights_balance; auto].
Qed.

Lemma valid_heights_delete_tree : forall t seq,
  valid_heights t -> valid_heights (delete_tree t seq).
Proof.
  induction t as [|h tk to ts tss l IHl r IHr]; intros seq Hvh; simpl; [exact I|].
  destruct Hvh as [_ [Hl Hr]].
  destruct (seq <? tk); [apply valid_heights_balance; auto|].
  destruct (seq >? tk); [apply valid_heights_balance; auto|].
  destruct l; [exact Hr|].
  destruct r as [|hr rk roid rsz rss rl rr]; [exact Hl|].
  destruct (min_node (Node hr rk roid rsz rss rl rr)) as [[mk mo] ms].
  apply valid_heights_balance; [exact Hl | apply valid_heights_remove_min; exact Hr].
Qed.

Lemma empty_balanced_queue : BalancedQueue SizeAugmentedQueue.empty.
Proof.
  unfold BalancedQueue, SizeAugmentedQueue.empty. simpl. split; exact I.
Qed.

Lemma enqueue_valid_heights : forall oid sz q,
  valid_heights q.(q_tree) ->
  valid_heights (SizeAugmentedQueue.enqueue oid sz q).(q_tree).
Proof.
  intros oid sz q Hvh. unfold SizeAugmentedQueue.enqueue. simpl.
  apply valid_heights_insert_tree; exact Hvh.
Qed.

Lemma cancel_valid_heights : forall oid rq full q,
  valid_heights q.(q_tree) ->
  valid_heights (fst (fst (SizeAugmentedQueue.cancel oid rq full q))).(q_tree).
Proof.
  intros oid rq full q Hvh. unfold SizeAugmentedQueue.cancel.
  destruct (SizeAugmentedQueue.OrderMap.find oid (id_to_seq q)); [|exact Hvh].
  destruct full; simpl; [apply valid_heights_delete_tree | apply valid_heights_update_size_tree]; exact Hvh.
Qed.
