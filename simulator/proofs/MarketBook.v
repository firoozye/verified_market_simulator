From Stdlib Require Export ZArith.
From Stdlib Require Export String.
From Stdlib Require Export List.
From Stdlib Require Export FSets.FMapAVL.
From Stdlib Require Export FSets.FMapFacts.
From Stdlib Require Export Structures.OrderedTypeEx.

Require Import Models.

Module OrderMap := FMapAVL.Make Z_as_OT.
Module OrderMapFacts := FMapFacts.WFacts_fun Z_as_OT OrderMap.
Module PriceMap := FMapAVL.Make Z_as_OT.

Definition order_queue := list (Z * Z).

Record price_level : Type := {
  total_volume : Z;
  queue_rev : order_queue
}.

Record t : Type := {
  orders : OrderMap.t order;
  bids : PriceMap.t price_level;
  asks : PriceMap.t price_level
}.

Definition empty : t := {|
  orders := OrderMap.empty order;
  bids := PriceMap.empty price_level;
  asks := PriceMap.empty price_level
|}.

Definition get_next_queue_position (book : t) (price : Z) (dir : side) : Z :=
  let map := match dir with
  | Sell => book.(asks)
  | Buy => book.(bids)
  end in
  match PriceMap.find price map with
  | None => 0%Z
  | Some l => l.(total_volume)
  end.

Fixpoint filter_and_shift (oid : Z) (remove_qty : Z) (is_full_remove : bool)
                          (queue : order_queue) (acc : order_queue)
                          (delta : Z) (start_pos : Z) : (order_queue * Z * Z) :=
  match queue with
  | nil => (acc, delta, start_pos)
  | (q_oid, q_pos) :: rest =>
      if Z.eqb q_oid oid then
        let next_delta := Z.opp remove_qty in
        let next_acc := if is_full_remove then acc else (q_oid, q_pos) :: acc in
        filter_and_shift oid remove_qty is_full_remove rest next_acc next_delta q_pos
      else
        filter_and_shift oid remove_qty is_full_remove rest ((q_oid, (q_pos + delta)%Z) :: acc) delta start_pos
  end.

Definition apply_queue_reduction (oid : Z) (remove_qty : Z) (old_level : price_level) (is_full_remove : bool) : (price_level * Z * Z) :=
  let queue := rev old_level.(queue_rev) in
  let '(new_queue_rev, delta, start_pos) := filter_and_shift oid remove_qty is_full_remove queue nil 0%Z 0%Z in
  let new_total_volume := (old_level.(total_volume) - remove_qty)%Z in
  ({| total_volume := new_total_volume; queue_rev := new_queue_rev |}, delta, start_pos).

Definition get_target_order_details (book : t) (msg : message) : (option Z * Z * bool) :=
  match OrderMap.find msg.(order_val).(id) book.(orders) with
  | Some target_order =>
      let is_full_remove := match msg.(event_type_val) with
                            | Delete => true
                            | _ => Z.leb target_order.(size) msg.(order_val).(size)
                            end in
      (Some msg.(order_val).(id), Z.min msg.(order_val).(size) target_order.(size), is_full_remove)
  | None =>
      let anon_id := Z.opp msg.(order_val).(price) in
      match OrderMap.find anon_id book.(orders) with
      | Some target_order =>
          let is_full_remove := Z.leb target_order.(size) msg.(order_val).(size) in
          (Some anon_id, Z.min msg.(order_val).(size) target_order.(size), is_full_remove)
      | None =>
          (None, msg.(order_val).(size), false)
      end
  end.

Definition reduce_liquidity (book : t) (msg : message) : (t * queue_position_delta) :=
  let '(target_order_id_opt, remove_qty, is_full_remove) :=
    match msg.(event_type_val) with
    | ExecuteHidden => (None, 0%Z, false)
    | _ => get_target_order_details book msg
    end in
  match target_order_id_opt with
  | None =>
      let target_map := match msg.(direction) with | Sell => book.(asks) | Buy => book.(bids) end in
      let visible_level_opt := PriceMap.find msg.(order_val).(price) target_map in
      let total_visible_size := match visible_level_opt with | Some l => l.(total_volume) | None => 0%Z end in
      if Z.gtb total_visible_size 0%Z then
        match visible_level_opt with
        | None => (* impossible *)
            (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := total_visible_size |})
        | Some level =>
            let new_volume := Z.max 0%Z (level.(total_volume) - remove_qty)%Z in
            let new_map :=
              if (Z.eqb new_volume 0%Z) && (match level.(queue_rev) with nil => true | _ => false end) then
                PriceMap.remove msg.(order_val).(price) target_map
              else
                PriceMap.add msg.(order_val).(price) {| total_volume := new_volume; queue_rev := level.(queue_rev) |} target_map
            in
            let new_book := match msg.(direction) with
              | Sell => {| orders := book.(orders); bids := book.(bids); asks := new_map |}
              | Buy => {| orders := book.(orders); bids := new_map; asks := book.(asks) |}
            end in
            (new_book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := Z.opp remove_qty; start_queue_position := 0%Z |})
        end
      else
        (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := total_visible_size |})
  | Some target_order_id =>
      match OrderMap.find target_order_id book.(orders) with
      | None => (* impossible if get_target_order_details works *)
         (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |})
      | Some target_order =>
          let new_orders :=
            if is_full_remove then OrderMap.remove target_order_id book.(orders)
            else OrderMap.add target_order_id {| id := target_order.(id); size := (target_order.(size) - remove_qty)%Z; price := target_order.(price) |} book.(orders)
          in
          let update_side map :=
            match PriceMap.find target_order.(price) map with
            | None => (map, 0%Z, 0%Z) (* impossible *)
            | Some old_level =>
                let '(new_level, delta, start_pos) := apply_queue_reduction target_order_id remove_qty old_level is_full_remove in
                let new_map :=
                  if (Z.gtb new_level.(total_volume) 0%Z) || (match new_level.(queue_rev) with nil => false | _ => true end) then
                    PriceMap.add target_order.(price) new_level map
                  else
                    PriceMap.remove target_order.(price) map
                in
                (new_map, delta, start_pos)
            end
          in
          match msg.(direction) with
          | Sell =>
              let '(new_asks, delta, start_pos) := update_side book.(asks) in
              ({| orders := new_orders; bids := book.(bids); asks := new_asks |},
               {| delta_side := Sell; delta_price := target_order.(price); delta_val := delta; start_queue_position := start_pos |})
          | Buy =>
              let '(new_bids, delta, start_pos) := update_side book.(bids) in
              ({| orders := new_orders; bids := new_bids; asks := book.(asks) |},
               {| delta_side := Buy; delta_price := target_order.(price); delta_val := delta; start_queue_position := start_pos |})
          end
      end
  end.

Definition process_initial_order (book : t) (msg : message) : t :=
  let is_buy := match msg.(direction) with Buy => true | Sell => false end in
  let final_orders := OrderMap.add msg.(order_val).(id) msg.(order_val) book.(orders) in
  if is_buy then
    let new_bids :=
      let level :=
        match PriceMap.find msg.(order_val).(price) book.(bids) with
        | Some l => {| total_volume := (l.(total_volume) + msg.(order_val).(size))%Z; queue_rev := (msg.(order_val).(id), l.(total_volume)) :: l.(queue_rev) |}
        | None => {| total_volume := msg.(order_val).(size); queue_rev := ((msg.(order_val).(id), 0%Z) :: nil) |}
        end
      in
      PriceMap.add msg.(order_val).(price) level book.(bids)
    in
    {| orders := final_orders; bids := new_bids; asks := book.(asks) |}
  else
    let new_asks :=
      let level :=
        match PriceMap.find msg.(order_val).(price) book.(asks) with
        | Some l => {| total_volume := (l.(total_volume) + msg.(order_val).(size))%Z; queue_rev := (msg.(order_val).(id), l.(total_volume)) :: l.(queue_rev) |}
        | None => {| total_volume := msg.(order_val).(size); queue_rev := ((msg.(order_val).(id), 0%Z) :: nil) |}
        end
      in
      PriceMap.add msg.(order_val).(price) level book.(asks)
    in
    {| orders := final_orders; bids := book.(bids); asks := new_asks |}.

Definition process_message (book : t) (msg : message) : (t * queue_position_delta) :=
  let default_delta := {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |} in
  match msg.(event_type_val) with
  | Submit => (process_initial_order book msg, default_delta)
  | Cancel => let '(b, _) := reduce_liquidity book msg in (b, default_delta)
  | Delete => let '(b, _) := reduce_liquidity book msg in (b, default_delta)
  | ExecuteVisible => let '(b, _) := reduce_liquidity book msg in (b, default_delta)
  | ExecuteHidden => let '(b, _) := reduce_liquidity book msg in (b, default_delta)
  | _ => (book, default_delta)
  end.

Fixpoint take_n {A} (n : nat) (l : list A) : list A :=
  match n, l with
  | O, _ => nil
  | _, nil => nil
  | S n', x :: xs => x :: take_n n' xs
  end.

Fixpoint combine_levels (fuel : nat) (asks bids : list (Z * price_level)) (acc : list Z) : list Z :=
  match fuel with
  | O => rev acc
  | S f =>
      match asks, bids with
      | nil, nil => rev acc
      | (ap, al) :: at_asks, (bp, bl) :: bt_bids =>
          combine_levels f at_asks bt_bids (bl.(total_volume) :: bp :: al.(total_volume) :: ap :: acc)
      | (ap, al) :: at_asks, nil =>
          combine_levels f at_asks nil (0%Z :: 0%Z :: al.(total_volume) :: ap :: acc)
      | nil, (bp, bl) :: bt_bids =>
          combine_levels f nil bt_bids (bl.(total_volume) :: bp :: 0%Z :: 0%Z :: acc)
      end
  end.

Definition get_top_n_levels (book : t) (n : nat) : list Z :=
  let best_asks := take_n n (PriceMap.elements book.(asks)) in
  let best_bids := take_n n (rev (PriceMap.elements book.(bids))) in
  combine_levels n best_asks best_bids nil.

(* ========================================== *)
(* Formal Verification: Exchange Invariants   *)
(* ========================================== *)

Require Import Coq.ZArith.ZArith.
Require Import Coq.micromega.Lia.
Require Import Coq.Lists.List.
Import ListNotations.

Fixpoint queue_volume (orders_map : OrderMap.t order) (q : order_queue) : Z :=
  match q with
  | nil => 0%Z
  | (oid, _) :: rest =>
      match OrderMap.find oid orders_map with
      | Some ord => (ord.(size) + queue_volume orders_map rest)%Z
      | None => queue_volume orders_map rest
      end
  end.


Fixpoint filter_and_shift_spec (oid : Z) (remove_qty : Z) (is_full_remove : bool)
                               (queue : order_queue) (delta : Z) (start_pos : Z) 
                               : (order_queue * Z * Z) :=
  match queue with
  | nil => (nil, delta, start_pos)
  | (q_oid, q_pos) :: rest =>
      if Z.eqb q_oid oid then
        let next_delta := Z.opp remove_qty in
        let '(new_rest, final_delta, final_start) := filter_and_shift_spec oid remove_qty is_full_remove rest next_delta q_pos in
        let new_q := if is_full_remove then new_rest else (q_oid, q_pos) :: new_rest in
        (new_q, final_delta, final_start)
      else
        let '(new_rest, final_delta, final_start) := filter_and_shift_spec oid remove_qty is_full_remove rest delta start_pos in
        ((q_oid, (q_pos + delta)%Z) :: new_rest, final_delta, final_start)
  end.

Lemma filter_and_shift_equiv :
  forall (q : order_queue) (oid remove_qty : Z) (is_full : bool) (acc : order_queue) (delta start_pos : Z),
  filter_and_shift oid remove_qty is_full q acc delta start_pos =
  let '(spec_q, fd, fs) := filter_and_shift_spec oid remove_qty is_full q delta start_pos in
  (rev spec_q ++ acc, fd, fs).
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros.
  - simpl. reflexivity.
  - simpl. destruct (Z.eqb q_oid oid) eqn:Heq.
    + destruct is_full eqn:Hfull.
      * specialize (IH oid remove_qty true acc (- remove_qty)%Z q_pos).
        rewrite IH.
        destruct (filter_and_shift_spec oid remove_qty true rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl. reflexivity.
      * specialize (IH oid remove_qty false ((q_oid, q_pos) :: acc) (- remove_qty)%Z q_pos).
        rewrite IH.
        destruct (filter_and_shift_spec oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl. rewrite <- app_assoc. simpl. reflexivity.
    + specialize (IH oid remove_qty is_full ((q_oid, (q_pos + delta)%Z) :: acc) delta start_pos).
      rewrite IH.
      destruct (filter_and_shift_spec oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs].
      simpl. rewrite <- app_assoc. simpl. reflexivity.
Qed.

Theorem filter_and_shift_spec_length :
  forall (q : order_queue) (oid remove_qty : Z) (is_full : bool) (delta start_pos : Z),
  length (let '(new_q, _, _) := filter_and_shift_spec oid remove_qty is_full q delta start_pos in new_q) 
  <= length q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros.
  - simpl. lia.
  - simpl. destruct (Z.eqb q_oid oid).
    + destruct is_full.
      * specialize (IH oid remove_qty true (- remove_qty)%Z q_pos).
        destruct (filter_and_shift_spec oid remove_qty true rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl. lia.
      * specialize (IH oid remove_qty false (- remove_qty)%Z q_pos).
        destruct (filter_and_shift_spec oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl. lia.
    + specialize (IH oid remove_qty is_full delta start_pos).
      destruct (filter_and_shift_spec oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs].
      simpl. lia.
Qed.

Theorem filter_and_shift_length :
  forall (oid remove_qty : Z) (is_full : bool) (q acc : order_queue) (delta start_pos : Z),
  length (let '(new_q, _, _) := filter_and_shift oid remove_qty is_full q acc delta start_pos in new_q) 
  <= length q + length acc.
Proof.
  intros.
  rewrite filter_and_shift_equiv.
  pose proof (filter_and_shift_spec_length q oid remove_qty is_full delta start_pos) as Hlen.
  destruct (filter_and_shift_spec oid remove_qty is_full q delta start_pos) as [[spec_q fd] fs].
  rewrite app_length.
  rewrite rev_length.
  lia.
Qed.

Theorem filter_and_shift_spec_preserves_elements :
  forall (q : order_queue) (oid remove_qty : Z) (is_full : bool) (delta start_pos : Z) (x : Z),
  x <> oid ->
  In x (map fst (let '(new_q, _, _) := filter_and_shift_spec oid remove_qty is_full q delta start_pos in new_q)) <->
  In x (map fst q).
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros.
  - simpl. reflexivity.
  - simpl. destruct (Z.eqb q_oid oid) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst.
      destruct is_full.
      * specialize (IH oid remove_qty true (- remove_qty)%Z q_pos x H).
        destruct (filter_and_shift_spec oid remove_qty true rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl in *. rewrite IH. split.
        -- intro HIn. right. exact HIn.
        -- intro HIn. destruct HIn.
           ++ exfalso. apply H. symmetry. exact H0.
           ++ exact H0.
      * specialize (IH oid remove_qty false (- remove_qty)%Z q_pos x H).
        destruct (filter_and_shift_spec oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl in *. rewrite IH. split.
        -- intro HIn. exact HIn.
        -- intro HIn. exact HIn.
    + apply Z.eqb_neq in Heq.
      specialize (IH oid remove_qty is_full delta start_pos x H).
      destruct (filter_and_shift_spec oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs].
      simpl in *. rewrite IH. reflexivity.
Qed.

Theorem filter_and_shift_preserves_elements :
  forall (oid remove_qty : Z) (is_full : bool) (q acc : order_queue) (delta start_pos : Z) (x : Z),
  x <> oid ->
  In x (map fst (let '(new_q, _, _) := filter_and_shift oid remove_qty is_full q acc delta start_pos in new_q)) <->
  In x (map fst q) \/ In x (map fst acc).
Proof.
  intros.
  rewrite filter_and_shift_equiv.
  pose proof (filter_and_shift_spec_preserves_elements q oid remove_qty is_full delta start_pos x H) as Hpres.
  destruct (filter_and_shift_spec oid remove_qty is_full q delta start_pos) as [[spec_q fd] fs].
  rewrite map_app.
  rewrite in_app_iff.
  rewrite map_rev.
  rewrite <- in_rev.
  rewrite Hpres.
  reflexivity.
Qed.

Fixpoint ValidQueue (orders_map : OrderMap.t order) (q : order_queue) (lower_bound : Z) : Prop :=
  match q with
  | nil => True
  | (oid, q_pos) :: rest =>
      (lower_bound <= q_pos)%Z /\
      exists ord, OrderMap.find oid orders_map = Some ord /\
      ValidQueue orders_map rest (q_pos + ord.(size))%Z
  end.

Fixpoint NoDup_OIDs (q : order_queue) : Prop :=
  match q with
  | nil => True
  | (oid, _) :: rest => ~ In oid (map fst rest) /\ NoDup_OIDs rest
  end.

Lemma ValidQueue_weaken :
  forall orders_map q b1 b2,
  ValidQueue orders_map q b1 ->
  (b2 <= b1)%Z ->
  ValidQueue orders_map q b2.
Proof.
  induction q as [| [oid q_pos] rest IH]; intros b1 b2 Hval Hle.
  - exact I.
  - simpl in *. destruct Hval as [Hpos [ord [Hfind Hrest]]].
    split; [lia|].
    exists ord; split; auto.
Qed.

Lemma ValidQueue_orders_compat :
  forall q orders_map new_orders bound,
  ValidQueue orders_map q bound ->
  (forall oid, In oid (map fst q) -> OrderMap.find oid new_orders = OrderMap.find oid orders_map) ->
  ValidQueue new_orders q bound.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map new_orders bound Hval Hcompat.
  - exact I.
  - simpl in *. destruct Hval as [Hpos [ord [Hfind Hrest]]].
    split; [lia|].
    exists ord. split.
    + rewrite Hcompat by (left; reflexivity).
      exact Hfind.
    + eapply IH; eauto.
Qed.

Lemma ValidQueue_filter_spec :
  forall (q : order_queue) (orders_map : OrderMap.t order) (bound target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool) (delta start_pos : Z),
  ValidQueue orders_map q bound ->
  NoDup_OIDs q ->
  OrderMap.find target_oid orders_map = Some target_ord ->
  (0 <= remove_qty <= size target_ord)%Z ->
  (delta <= 0)%Z ->
  ValidQueue (if is_full then OrderMap.remove target_oid orders_map
              else OrderMap.add target_oid ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} : order) orders_map)
             (let '(new_q, _, _) := filter_and_shift_spec target_oid remove_qty is_full q delta start_pos in new_q)
             (bound + delta)%Z.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map bound target_oid target_ord remove_qty is_full delta start_pos Hval Hnodup Hfind Hqty Hdelta.
  - simpl. exact I.
  - simpl in Hval. destruct Hval as [Hpos [ord [Hfind_q Hrest]]].
    simpl in Hnodup. destruct Hnodup as [Hnotin Hnodup_rest].
    simpl. destruct (Z.eqb q_oid target_oid) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst q_oid.
      rewrite Hfind in Hfind_q. injection Hfind_q as Heq_ord. subst ord.
      destruct is_full.
      * specialize (IH orders_map (q_pos + size target_ord)%Z target_oid target_ord remove_qty true (- remove_qty)%Z q_pos Hrest Hnodup_rest Hfind Hqty).
        assert (Hdelta_new: (- remove_qty <= 0)%Z) by lia.
        specialize (IH Hdelta_new).
        destruct (filter_and_shift_spec target_oid remove_qty true rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl in *. apply (ValidQueue_weaken _ _ (q_pos + size target_ord + - remove_qty)%Z).
        -- exact IH.
        -- lia.
      * specialize (IH orders_map (q_pos + size target_ord)%Z target_oid target_ord remove_qty false (- remove_qty)%Z q_pos Hrest Hnodup_rest Hfind Hqty).
        assert (Hdelta_new: (- remove_qty <= 0)%Z) by lia.
        specialize (IH Hdelta_new).
        destruct (filter_and_shift_spec target_oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl in *. split; [lia|].
        exists ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} : order).
        split.
        -- apply OrderMapFacts.add_eq_o. reflexivity.
        -- apply (ValidQueue_weaken _ _ (q_pos + size target_ord + - remove_qty)%Z).
           ++ exact IH.
           ++ simpl. lia.
    + apply Z.eqb_neq in Heq.
      specialize (IH orders_map (q_pos + size ord)%Z target_oid target_ord remove_qty is_full delta start_pos Hrest Hnodup_rest Hfind Hqty Hdelta).
      destruct (filter_and_shift_spec target_oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs].
      simpl in *. split; [lia|].
      exists ord. split.
      * destruct is_full.
        -- rewrite OrderMapFacts.remove_neq_o; auto.
        -- rewrite OrderMapFacts.add_neq_o; auto.
      * apply (ValidQueue_weaken _ _ (q_pos + size ord + delta)%Z).
        -- exact IH.
        -- lia.
Qed.

Lemma queue_volume_compat :
  forall q orders_map new_orders,
  NoDup_OIDs q ->
  (forall oid, In oid (map fst q) -> OrderMap.find oid new_orders = OrderMap.find oid orders_map) ->
  queue_volume new_orders q = queue_volume orders_map q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map new_orders Hnodup Hcompat.
  - reflexivity.
  - simpl in Hnodup. destruct Hnodup as [Hnotin Hnodup_rest].
    simpl. rewrite Hcompat by (left; reflexivity).
    destruct (OrderMap.find q_oid orders_map).
    + erewrite IH; eauto. intros oid HIn. apply Hcompat. right. exact HIn.
    + erewrite IH; eauto. intros oid HIn. apply Hcompat. right. exact HIn.
Qed.

Lemma queue_volume_shift :
  forall q orders_map target_oid remove_qty is_full delta start_pos new_q fd fs,
  ~ In target_oid (map fst q) ->
  filter_and_shift_spec target_oid remove_qty is_full q delta start_pos = (new_q, fd, fs) ->
  queue_volume orders_map new_q = queue_volume orders_map q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map target_oid remove_qty is_full delta start_pos new_q fd fs Hnotin Heq_filter.
  - simpl in Heq_filter. injection Heq_filter as Heq_new _ _. subst new_q. reflexivity.
  - simpl in Hnotin.
    simpl in Heq_filter. destruct (Z.eqb q_oid target_oid) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst q_oid.
      exfalso. apply Hnotin. left. reflexivity.
    + destruct (filter_and_shift_spec target_oid remove_qty is_full rest delta start_pos) as [[rest_new r_fd] r_fs] eqn:Hfilter_rest.
      injection Heq_filter as Heq_new _ _. subst new_q.
      simpl. destruct (OrderMap.find q_oid orders_map).
      * assert (Hnotin_rest: ~ In target_oid (map fst rest)) by (intro H; apply Hnotin; right; exact H).
        erewrite IH; eauto.
      * assert (Hnotin_rest: ~ In target_oid (map fst rest)) by (intro H; apply Hnotin; right; exact H).
        erewrite IH; eauto.
Qed.

Lemma queue_volume_filter_spec :
  forall (q : order_queue) (orders_map : OrderMap.t order) (target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool) (delta start_pos : Z),
  In target_oid (map fst q) ->
  NoDup_OIDs q ->
  OrderMap.find target_oid orders_map = Some target_ord ->
  (0 <= remove_qty <= size target_ord)%Z ->
  (is_full = true -> remove_qty = size target_ord) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map
                    else OrderMap.add target_oid ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} : order) orders_map in
  queue_volume new_orders (let '(new_q, _, _) := filter_and_shift_spec target_oid remove_qty is_full q delta start_pos in new_q) =
  (queue_volume orders_map q - remove_qty)%Z.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map target_oid target_ord remove_qty is_full delta start_pos HIn Hnodup Hfind Hqty Hfull.
  - simpl in HIn. contradiction.
  - simpl in Hnodup. destruct Hnodup as [Hnotin Hnodup_rest].
    simpl. destruct (Z.eqb q_oid target_oid) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst q_oid.
      destruct is_full eqn:His_full.
      * assert (remove_qty = size target_ord) by (apply Hfull; reflexivity). subst remove_qty.
        destruct (filter_and_shift_spec target_oid (size target_ord) true rest (- size target_ord) q_pos) as [[new_q fd] fs] eqn:Hfilter.
        erewrite queue_volume_shift; eauto.
        rewrite (queue_volume_compat rest orders_map (OrderMap.remove target_oid orders_map)); auto.
        -- rewrite Hfind. lia.
        -- intros oid HIn_rest. rewrite OrderMapFacts.remove_neq_o.
           ++ reflexivity.
           ++ intro Heq_oid. subst. apply Hnotin in HIn_rest. exact HIn_rest.
      * destruct (filter_and_shift_spec target_oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs] eqn:Hfilter.
        simpl. rewrite OrderMapFacts.add_eq_o by reflexivity.
        erewrite queue_volume_shift; eauto.
        rewrite (queue_volume_compat rest orders_map (OrderMap.add target_oid ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |}) orders_map)); auto.
        -- rewrite Hfind. simpl. lia.
        -- intros oid HIn_rest. rewrite OrderMapFacts.add_neq_o.
           ++ reflexivity.
           ++ intro Heq_oid. subst. apply Hnotin in HIn_rest. exact HIn_rest.
    + apply Z.eqb_neq in Heq.
      destruct (filter_and_shift_spec target_oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs] eqn:Hfilter.
      simpl in HIn. destruct HIn as [HIn | HIn].
      * apply Heq in HIn. contradiction.
      * specialize (IH orders_map target_oid target_ord remove_qty is_full delta start_pos HIn Hnodup_rest Hfind Hqty Hfull).
        simpl. rewrite Hfilter in IH.
        destruct is_full.
        -- rewrite OrderMapFacts.remove_neq_o; [|intro Heq_rev; apply Heq; symmetry; exact Heq_rev].
           destruct (OrderMap.find q_oid orders_map).
           ++ rewrite IH. lia.
           ++ rewrite IH. lia.
        -- rewrite OrderMapFacts.add_neq_o; [|intro Heq_rev; apply Heq; symmetry; exact Heq_rev].
           destruct (OrderMap.find q_oid orders_map).
           ++ rewrite IH. lia.
           ++ rewrite IH. lia.
Qed.

