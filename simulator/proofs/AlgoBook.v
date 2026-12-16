From Coq Require Import ZArith List Lia Bool.
From Coq Require Import FSets.FMapFacts Structures.OrderedTypeEx.
Require Import proofs.Models.
Require Import proofs.MarketBook.
Require Import proofs.TreeBook.
Require Import proofs.TreeRefinement.
Require Import proofs.UniqueSide.
Require Import proofs.ValidMessageDecider.
Require Import proofs.TotalEngine.
Require Import proofs.TimePriority.
Require Import proofs.DeltaSoundness.

Import ListNotations.
Open Scope Z_scope.

Module PM := MarketBook.PriceMap.
Module OM := MarketBook.OrderMap.
Module PF := MarketBook.PriceMapFacts.
Module OF := MarketBook.OrderMapFacts.

(* ========================================================================= *)
(* Section 1: Data Types and Basic Helpers                                   *)
(* ========================================================================= *)

Record strategy_order : Type := {
  so_id : Z;
  so_seq : nat;
  so_side : side;
  so_price : Z;
  so_size : Z;
  so_queue_pos : Z;
  so_filled : Z
}.

Definition match_side (s1 s2 : side) : bool :=
  match s1, s2 with
  | Buy, Buy => true
  | Sell, Sell => true
  | _, _ => false
  end.

Lemma match_side_refl : forall s, match_side s s = true.
Proof. destruct s; reflexivity. Qed.

Lemma match_side_eq : forall s1 s2, match_side s1 s2 = true <-> s1 = s2.
Proof. destruct s1, s2; split; intro H; try reflexivity; try discriminate. Qed.

(* Canonical queue position update rule *)
Definition canonical_apply_delta (d : queue_position_delta) (so : strategy_order) : strategy_order :=
  if (match_side d.(delta_side) so.(so_side)) && (Z.eqb d.(delta_price) so.(so_price)) then
    if Z.leb d.(start_queue_position) so.(so_queue_pos) then
      let new_pos := Z.max d.(start_queue_position) (so.(so_queue_pos) + d.(delta_val))%Z in
      {| so_id := so.(so_id);
         so_seq := so.(so_seq);
         so_side := so.(so_side);
         so_price := so.(so_price);
         so_size := so.(so_size);
         so_queue_pos := new_pos;
         so_filled := so.(so_filled) |}
    else so
  else so.

Lemma canonical_apply_delta_pos_monotone : forall d so,
  (d.(delta_val) <= 0)%Z ->
  (canonical_apply_delta d so).(so_queue_pos) <= so.(so_queue_pos).
Proof.
  intros d so Hval.
  unfold canonical_apply_delta.
  destruct (match_side (delta_side d) (so_side so) && (delta_price d =? so_price so))%bool; [| lia].
  destruct (start_queue_position d <=? so_queue_pos so) eqn:Hle; [| lia].
  simpl.
  apply Z.leb_le in Hle.
  apply Z.max_lub; lia.
Qed.

Lemma canonical_apply_delta_id : forall d so,
  d.(delta_val) = 0 ->
  d.(start_queue_position) = 0 ->
  (0 <= so.(so_queue_pos))%Z ->
  canonical_apply_delta d so = so.
Proof.
  intros d so Hval Hsp Hpos.
  unfold canonical_apply_delta.
  destruct (match_side (delta_side d) (so_side so) && (delta_price d =? so_price so))%bool; [| reflexivity].
  rewrite Hsp.
  assert (Hle : (0 <=? so_queue_pos so) = true) by (apply Z.leb_le; exact Hpos).
  rewrite Hle.
  rewrite Hval.
  rewrite Z.add_0_r.
  rewrite Z.max_r by exact Hpos.
  destruct so; reflexivity.
Qed.

(* ========================================================================= *)
(* Section 2: Level IDs, Volume, and Prefix Survivors                        *)
(*                                                                           *)
(* The definitions below formalize the exact antecedent order prefix and its *)
(* aggregate volume. The theorems proved in this module establish monotonic  *)
(* position bounds (canonical_apply_delta_pos_monotone and                   *)
(* fold_canonical_apply_delta_monotone) and aggregate fill soundness with    *)
(* volume conservation (level_fill_soundness). Exact prefix volume equality  *)
(* under general dynamic traces (Theorem 1 in the design spec) is a target   *)
(* specification property not yet mechanized in this development.            *)
(* ========================================================================= *)

Definition tree_level_ids (tb : tree_book) (s : side) (p : Z) : list Z :=
  TimePriority.level_ids (TreeRefinement.abs_book tb) s p.

Definition prefix_volume (tb : tree_book) (s : side) (p : Z) (ids : list Z) : Z :=
  fold_left (fun acc oid =>
    match MarketBook.OrderMap.find oid (MarketBook.orders (TreeRefinement.abs_book tb)) with
    | Some ord => (acc + ord.(size))%Z
    | None => acc
    end) ids 0%Z.

Definition filter_survivors (tb : tree_book) (s : side) (p : Z) (prefix : list Z) : list Z :=
  filter (fun o => if in_dec Z.eq_dec o (tree_level_ids tb s p) then true else false) prefix.

(* Multi-step run producing deltas *)
Fixpoint tree_safe_run_deltas (tb : tree_book) (msgs : list message)
  : tree_book * list queue_position_delta :=
  match msgs with
  | [] => (tb, [])
  | m :: ms =>
      let '((tb', delta), _) := tree_safe_process_message tb m in
      let '(tb_final, deltas) := tree_safe_run_deltas tb' ms in
      (tb_final, delta :: deltas)
  end.

(* ========================================================================= *)
(* Section 3: Fill Matching and Conservation of Volume                       *)
(* ========================================================================= *)

Definition match_execution_single (d : queue_position_delta) (avail_vol : Z) (so : strategy_order)
  : (strategy_order * Z * Z) :=
  if (match_side d.(delta_side) so.(so_side)) && (Z.eqb d.(delta_price) so.(so_price)) then
    if Z.leb d.(start_queue_position) so.(so_queue_pos) then
      let exec_qty := (- d.(delta_val))%Z in
      let exec_start := d.(start_queue_position) in
      let exec_end := (exec_start + exec_qty)%Z in
      let so_start := so.(so_queue_pos) in
      let so_rem := (so.(so_size) - so.(so_filled))%Z in
      let so_end := (so_start + so_rem)%Z in
      let overlap := Z.max 0%Z (Z.min exec_end so_end - so_start)%Z in
      let fill := Z.min so_rem (Z.min overlap avail_vol) in
      let new_avail := (avail_vol - fill)%Z in
      let so_pos_updated := canonical_apply_delta d so in
      let new_pos := if (fill >? 0)%Z then 0%Z else so_pos_updated.(so_queue_pos) in
      let so' := {| so_id := so.(so_id);
                    so_seq := so.(so_seq);
                    so_side := so.(so_side);
                    so_price := so.(so_price);
                    so_size := so.(so_size);
                    so_queue_pos := new_pos;
                    so_filled := (so.(so_filled) + fill)%Z |} in
      (so', fill, new_avail)
    else (so, 0%Z, avail_vol)
  else (so, 0%Z, avail_vol).

Fixpoint match_execution_level (d : queue_position_delta) (avail : Z) (orders : list strategy_order)
  : (list strategy_order * list Z * Z) :=
  match orders with
  | nil => (nil, nil, avail)
  | so :: rest =>
      let '(so', fill, avail') := match_execution_single d avail so in
      let '(rest', fills', final_avail) := match_execution_level d avail' rest in
      (so' :: rest', fill :: fills', final_avail)
  end.

Lemma match_execution_single_sound : forall d avail so so' fill avail',
  (d.(delta_val) <= 0)%Z ->
  (0 <= avail)%Z ->
  (0 <= so.(so_queue_pos))%Z ->
  (so.(so_filled) <= so.(so_size))%Z ->
  match_execution_single d avail so = (so', fill, avail') ->
  (0 <= fill)%Z /\
  (fill <= avail)%Z /\
  avail' = (avail - fill)%Z /\
  (0 <= avail')%Z /\
  (so'.(so_queue_pos) <= so.(so_queue_pos))%Z /\
  (so'.(so_filled) <= so.(so_size))%Z /\
  (fill > 0%Z ->
    d.(delta_side) = so.(so_side) /\
    d.(delta_price) = so.(so_price) /\
    (d.(start_queue_position) <= so.(so_queue_pos))%Z /\
    (so.(so_queue_pos) < d.(start_queue_position) + (- d.(delta_val)))%Z).
Proof.
  intros d avail so so' fill avail' Hval Havail Hpos Hfilled Hmatch.
  unfold match_execution_single in Hmatch.
  destruct (match_side (delta_side d) (so_side so) && (delta_price d =? so_price so))%bool eqn:Hcond.
  - apply andb_true_iff in Hcond as [Hside Hprice].
    apply match_side_eq in Hside.
    apply Z.eqb_eq in Hprice.
    destruct (start_queue_position d <=? so_queue_pos so) eqn:Hle.
    + apply Z.leb_le in Hle.
      inversion Hmatch; subst so' fill avail'.
      cbn [so_queue_pos so_filled].
      assert (Hrem : (0 <= so_size so - so_filled so)%Z) by lia.
      assert (Hoverlap : (0 <= Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so))%Z).
      { apply Z.le_max_l. }
      assert (Hfill_nonneg : (0 <= Z.min (so_size so - so_filled so)
                                       (Z.min (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) avail))%Z).
      { apply Z.min_glb; [exact Hrem | apply Z.min_glb; assumption]. }
      assert (Hfill_le_avail : (Z.min (so_size so - so_filled so)
                                     (Z.min (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) avail) <= avail)%Z).
      { etransitivity; [apply Z.le_min_r | apply Z.le_min_r]. }
      assert (Hfill_le_rem : (Z.min (so_size so - so_filled so)
                                    (Z.min (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) avail) <= so_size so - so_filled so)%Z).
      { apply Z.le_min_l. }
      split; [lia |].
      split; [lia |].
      split; [lia |].
      split; [lia |].
      split.
      * destruct (Z.min (so_size so - so_filled so)
                        (Z.min (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) avail) >? 0)%Z eqn:Hpos_fill.
        -- lia.
        -- pose proof (canonical_apply_delta_pos_monotone d so Hval) as Hmono.
           exact Hmono.
      * split; [lia |].
        intro Hgt.
        split; [exact Hside | split; [exact Hprice | split; [exact Hle |]]].
        assert (Hoverlap_gt : (0 < Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so))%Z).
        { destruct (Z.le_gt_cases (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) 0); [| assumption].
          assert (H0 : (Z.min (so_size so - so_filled so)
                              (Z.min (Z.max 0 (Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)) avail) <= 0)%Z).
          { etransitivity; [apply Z.le_min_r | etransitivity; [apply Z.le_min_l | lia]]. }
          lia. }
        apply Z.max_lt_iff in Hoverlap_gt as [Hoverlap_gt | Hoverlap_gt]; [lia |].
        assert (Hdiff_gt : (0 < Z.min (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so)) - so_queue_pos so)%Z) by lia.
        assert (Hso_lt_exec_end : (so_queue_pos so < start_queue_position d + - delta_val d)%Z).
        { pose proof (Z.le_min_l (start_queue_position d + - delta_val d) (so_queue_pos so + (so_size so - so_filled so))).
          lia. }
        exact Hso_lt_exec_end.
    + inversion Hmatch; subst so' fill avail'.
      repeat split; try lia; try reflexivity.
  - inversion Hmatch; subst so' fill avail'.
    repeat split; try lia; try reflexivity.
Qed.

Lemma fold_left_add_nonneg : forall l (acc : Z),
  (0 <= acc)%Z ->
  (forall x, In x l -> (0 <= x)%Z) ->
  (0 <= fold_left Z.add l acc)%Z.
Proof.
  induction l as [|x xs IH]; intros acc Hacc Hpos; simpl.
  - exact Hacc.
  - apply IH.
    + assert (Hx : (0 <= x)%Z) by (apply Hpos; simpl; auto). lia.
    + intros y Hy. apply Hpos. simpl. auto.
Qed.

Lemma fold_left_add_acc : forall l acc,
  fold_left Z.add l acc = (acc + fold_left Z.add l 0)%Z.
Proof.
  induction l as [|x xs IH]; intros acc; simpl.
  - lia.
  - rewrite IH.
    rewrite (IH x).
    lia.
Qed.

Lemma fold_left_add_app : forall l1 l2 (acc : Z),
  fold_left Z.add (l1 ++ l2) acc = (fold_left Z.add l1 acc + fold_left Z.add l2 0)%Z.
Proof.
  intros l1 l2 acc.
  rewrite fold_left_app.
  rewrite (fold_left_add_acc l2 (fold_left Z.add l1 acc)).
  lia.
Qed.

Lemma match_execution_level_avail_conservation : forall orders d avail orders' fills final_avail,
  match_execution_level d avail orders = (orders', fills, final_avail) ->
  avail = (final_avail + fold_left Z.add fills 0%Z)%Z.
Proof.
  induction orders as [|so rest IH]; intros d avail orders' fills final_avail Hmatch; simpl in Hmatch.
  - inversion Hmatch; subst. simpl. lia.
  - destruct (match_execution_single d avail so) as [[so' fill] avail'] eqn:Hsingle.
    destruct (match_execution_level d avail' rest) as [[rest' fills'] favail] eqn:Hrest.
    inversion Hmatch; subst orders' fills final_avail.
    simpl.
    assert (Hcons1 : avail = (avail' + fill)%Z).
    { unfold match_execution_single in Hsingle.
      destruct (match_side (delta_side d) (so_side so) && (delta_price d =? so_price so))%bool;
        [destruct (start_queue_position d <=? so_queue_pos so); inversion Hsingle; subst; lia
        |inversion Hsingle; subst; lia]. }
    specialize (IH d avail' rest' fills' favail Hrest).
    rewrite IH in Hcons1.
    rewrite (fold_left_add_acc fills' fill).
    lia.
Qed.

Theorem level_fill_soundness_gen : forall d avail orders orders' fills final_avail,
  (d.(delta_val) <= 0)%Z ->
  (0 <= avail)%Z ->
  match_execution_level d avail orders = (orders', fills, final_avail) ->
  (forall so, In so orders -> (0 <= so.(so_queue_pos))%Z /\ (so.(so_filled) <= so.(so_size))%Z) ->
  (* 1. Total fills across level are bounded by available volume *)
  (fold_left Z.add fills 0%Z <= avail)%Z /\
  (0 <= final_avail)%Z /\
  (* 2. For every strategy order, position is monotonically non-increasing and fill is bounded *)
  (forall i so so' fill,
    nth_error orders i = Some so ->
    nth_error orders' i = Some so' ->
    nth_error fills i = Some fill ->
    (so'.(so_queue_pos) <= so.(so_queue_pos))%Z /\
    (so'.(so_filled) <= so.(so_size))%Z /\
    (fill > 0%Z ->
      d.(delta_side) = so.(so_side) /\
      d.(delta_price) = so.(so_price) /\
      (d.(start_queue_position) <= so.(so_queue_pos))%Z /\
      (so.(so_queue_pos) < d.(start_queue_position) + (- d.(delta_val)))%Z)).
Proof.
  intros d avail orders.
  revert d avail.
  induction orders as [|so rest IH]; intros d avail orders' fills final_avail Hval Havail Hmatch Hinv.
  - inversion Hmatch; subst. simpl.
    split; [lia | split; [lia | intros i so so' fill Hnth; destruct i; discriminate]].
  - simpl in Hmatch.
    destruct (match_execution_single d avail so) as [[so1 fill1] avail1] eqn:Hsingle.
    destruct (match_execution_level d avail1 rest) as [[rest1 fills1] favail1] eqn:Hrest.
    inversion Hmatch; subst orders' fills final_avail.
    assert (Hso_inv : (0 <= so_queue_pos so)%Z /\ (so_filled so <= so_size so)%Z).
    { apply Hinv. simpl. auto. }
    pose proof (match_execution_single_sound d avail so so1 fill1 avail1
                 Hval Havail (proj1 Hso_inv) (proj2 Hso_inv) Hsingle) as Hsingle_props.
    destruct Hsingle_props as [Hfill1_ge0 [Hfill1_le [Havail1_eq [Havail1_ge0 [Hpos_mono [Hfilled_le Hpenetrate]]]]]].
    assert (Hrest_inv : forall o, In o rest -> (0 <= so_queue_pos o)%Z /\ (so_filled o <= so_size o)%Z).
    { intros o Hin. apply Hinv. simpl. auto. }
    pose proof (match_execution_level_avail_conservation rest d avail1 rest1 fills1 favail1 Hrest) as Hcons.
    assert (Hfavail_ge0 : (0 <= favail1)%Z).
    { clear -Hrest Havail1_ge0 Hval Hrest_inv.
      revert avail1 Havail1_ge0 rest1 fills1 favail1 Hrest.
      induction rest as [|r rs IHr]; intros av Hav r1 f1 fav Hmatch; simpl in Hmatch.
      - inversion Hmatch; subst; lia.
      - destruct (match_execution_single d av r) as [[r' f'] av'] eqn:Hs.
        destruct (match_execution_level d av' rs) as [[rs' fs'] fav'] eqn:Hmr.
        inversion Hmatch; subst.
        assert (Hr_inv : (0 <= so_queue_pos r)%Z /\ (so_filled r <= so_size r)%Z).
        { apply Hrest_inv. simpl. auto. }
        pose proof (match_execution_single_sound d av r r' f' av' Hval Hav (proj1 Hr_inv) (proj2 Hr_inv) Hs) as (_ & _ & _ & Hav'_ge0 & _).
        apply (IHr (fun o Hin => Hrest_inv o (or_intror Hin)) av' Hav'_ge0 rs' fs' fav Hmr). }
    split.
    + change (fold_left Z.add (fill1 :: fills1) 0%Z) with (fold_left Z.add fills1 fill1).
      rewrite (fold_left_add_acc fills1 fill1).
      lia.
    + split; [exact Hfavail_ge0 |].
      intros i so_i so'_i fill_i Hnth_o Hnth_o' Hnth_f.
      destruct i as [|i'].
      * inversion Hnth_o; inversion Hnth_o'; inversion Hnth_f; subst so_i so'_i fill_i.
        split; [exact Hpos_mono | split; [exact Hfilled_le | exact Hpenetrate]].
      * simpl in Hnth_o, Hnth_o', Hnth_f.
        specialize (IH d avail1 rest1 fills1 favail1 Hval Havail1_ge0 Hrest Hrest_inv).
        destruct IH as [_ [_ IHorders]].
        apply (IHorders i' so_i so'_i fill_i Hnth_o Hnth_o' Hnth_f).
Qed.

Theorem level_fill_soundness : forall d orders orders' fills final_avail,
  (d.(delta_val) <= 0)%Z ->
  match_execution_level d (- d.(delta_val))%Z orders = (orders', fills, final_avail) ->
  (forall so, In so orders -> (0 <= so.(so_queue_pos))%Z /\ (so.(so_filled) <= so.(so_size))%Z) ->
  (* 1. Total fills across level are bounded by the delta's executed volume *)
  (fold_left Z.add fills 0%Z <= (- d.(delta_val)))%Z /\
  (0 <= final_avail)%Z /\
  (* 2. For every strategy order, position is monotonically non-increasing and fill is bounded *)
  (forall i so so' fill,
    nth_error orders i = Some so ->
    nth_error orders' i = Some so' ->
    nth_error fills i = Some fill ->
    (so'.(so_queue_pos) <= so.(so_queue_pos))%Z /\
    (so'.(so_filled) <= so.(so_size))%Z /\
    (fill > 0%Z ->
      d.(delta_side) = so.(so_side) /\
      d.(delta_price) = so.(so_price) /\
      (d.(start_queue_position) <= so.(so_queue_pos))%Z /\
      (so.(so_queue_pos) < d.(start_queue_position) + (- d.(delta_val)))%Z)).
Proof.
  intros d orders orders' fills final_avail Hval Hmatch Hinv.
  assert (Havail : (0 <= - delta_val d)%Z) by lia.
  apply (level_fill_soundness_gen d (- delta_val d)%Z orders orders' fills final_avail Hval Havail Hmatch Hinv).
Qed.

(* ========================================================================= *)
(* Section 4: Trace and Delta Queue Position Monotonicity                    *)
(* ========================================================================= *)

Lemma fold_canonical_apply_delta_monotone : forall deltas so,
  (forall d, In d deltas -> (d.(delta_val) <= 0)%Z) ->
  (fold_left (fun o d => canonical_apply_delta d o) deltas so).(so_queue_pos) <= so.(so_queue_pos).
Proof.
  induction deltas as [|d ds IH]; intros so Hvals; simpl.
  - lia.
  - specialize (IH (canonical_apply_delta d so)).
    assert (Hds : forall d0, In d0 ds -> (delta_val d0 <= 0)%Z).
    { intros d0 Hin. apply Hvals. simpl. auto. }
    specialize (IH Hds).
    assert (Hd : (delta_val d <= 0)%Z) by (apply Hvals; simpl; auto).
    pose proof (canonical_apply_delta_pos_monotone d so Hd) as Hmono.
    lia.
Qed.
