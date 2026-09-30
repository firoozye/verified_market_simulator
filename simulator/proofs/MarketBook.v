From Coq Require Export ZArith.
From Coq Require Export String.
From Coq Require Export List.
From Coq Require Export FSets.FMapAVL.
From Coq Require Export FSets.FMapFacts.
From Coq Require Export Structures.OrderedTypeEx.

Require Import proofs.Models.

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

Definition empty_queue : order_queue := nil.

Definition queue_is_empty (q : order_queue) : bool :=
  match q with nil => true | _ => false end.

Definition enqueue (oid : Z) (pos : Z) (sz : Z) (q : order_queue) : order_queue :=
  (oid, pos) :: q.

Definition cancel_queue (oid : Z) (remove_qty : Z) (is_full_remove : bool) (q : order_queue) : (order_queue * Z * Z) :=
  filter_and_shift oid remove_qty is_full_remove (rev q) nil 0%Z 0%Z.

Definition apply_queue_reduction (oid : Z) (remove_qty : Z) (old_level : price_level) (is_full_remove : bool) : (price_level * Z * Z) :=
  let '(new_queue_rev, delta, start_pos) := cancel_queue oid remove_qty is_full_remove old_level.(queue_rev) in
  let new_total_volume := (old_level.(total_volume) - remove_qty)%Z in
  ({| total_volume := new_total_volume; queue_rev := new_queue_rev |}, delta, start_pos).

Definition get_target_order_details (book : t) (msg : message) : (option Z * Z * bool) :=
  match OrderMap.find msg.(order_val).(id) book.(orders) with
  | Some target_order =>
      let is_full_remove := match msg.(event_type_val) with
                            | Delete => true
                            | _ => Z.leb target_order.(size) msg.(order_val).(size)
                            end in
      let qty := if is_full_remove then target_order.(size) else msg.(order_val).(size) in
      (Some msg.(order_val).(id), qty, is_full_remove)
  | None =>
      let anon_id := Z.opp msg.(order_val).(price) in
      match OrderMap.find anon_id book.(orders) with
      | Some target_order =>
          let is_full_remove := Z.leb target_order.(size) msg.(order_val).(size) in
          let qty := if is_full_remove then target_order.(size) else msg.(order_val).(size) in
          (Some anon_id, qty, is_full_remove)
      | None =>
          (None, msg.(order_val).(size), false)
      end
  end.

Definition reduce_liquidity (book : t) (msg : message) : (t * queue_position_delta) :=
  match msg.(event_type_val) with
  | ExecuteHidden => (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |})
  | _ =>
    let '(target_order_id_opt, remove_qty, is_full_remove) := get_target_order_details book msg in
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
              if (Z.eqb new_volume 0%Z) && (queue_is_empty level.(queue_rev)) then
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
            else OrderMap.add target_order_id {| id := target_order_id; size := (target_order.(size) - remove_qty)%Z; price := target_order.(price) |} book.(orders)
          in
          let update_side map :=
            match PriceMap.find target_order.(price) map with
            | None => (map, 0%Z, 0%Z) (* impossible *)
            | Some old_level =>
                let '(new_level, delta, start_pos) := apply_queue_reduction target_order_id remove_qty old_level is_full_remove in
                let new_map :=
                  if (Z.gtb new_level.(total_volume) 0%Z) || negb (queue_is_empty new_level.(queue_rev)) then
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
    end
  end.

Definition process_initial_order (book : t) (msg : message) : t :=
  let is_buy := match msg.(direction) with Buy => true | Sell => false end in
  let final_orders := OrderMap.add msg.(order_val).(id) msg.(order_val) book.(orders) in
  if is_buy then
    let new_bids :=
      let level :=
        match PriceMap.find msg.(order_val).(price) book.(bids) with
        | Some l => {| total_volume := (l.(total_volume) + msg.(order_val).(size))%Z; queue_rev := enqueue msg.(order_val).(id) l.(total_volume) msg.(order_val).(size) l.(queue_rev) |}
        | None => {| total_volume := msg.(order_val).(size); queue_rev := enqueue msg.(order_val).(id) 0%Z msg.(order_val).(size) empty_queue |}
        end
      in
      PriceMap.add msg.(order_val).(price) level book.(bids)
    in
    {| orders := final_orders; bids := new_bids; asks := book.(asks) |}
  else
    let new_asks :=
      let level :=
        match PriceMap.find msg.(order_val).(price) book.(asks) with
        | Some l => {| total_volume := (l.(total_volume) + msg.(order_val).(size))%Z; queue_rev := enqueue msg.(order_val).(id) l.(total_volume) msg.(order_val).(size) l.(queue_rev) |}
        | None => {| total_volume := msg.(order_val).(size); queue_rev := enqueue msg.(order_val).(id) 0%Z msg.(order_val).(size) empty_queue |}
        end
      in
      PriceMap.add msg.(order_val).(price) level book.(asks)
    in
    {| orders := final_orders; bids := book.(bids); asks := new_asks |}.

Definition process_message (book : t) (msg : message) : (t * queue_position_delta) :=
  let default_delta := {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |} in
  match msg.(event_type_val) with
  | Submit => (process_initial_order book msg, default_delta)
  | Cancel => reduce_liquidity book msg
  | Delete => reduce_liquidity book msg
  | ExecuteVisible => reduce_liquidity book msg
  | ExecuteHidden => reduce_liquidity book msg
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
      (lower_bound = q_pos)%Z /\
      exists ord, OrderMap.find oid orders_map = Some ord /\
      ValidQueue orders_map rest (q_pos + ord.(size))%Z
  end.

Fixpoint NoDup_OIDs (q : order_queue) : Prop :=
  match q with
  | nil => True
  | (oid, _) :: rest => ~ In oid (map fst rest) /\ NoDup_OIDs rest
  end.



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
  (is_full = true -> remove_qty = size target_ord) ->
  (delta <= 0)%Z ->
  (In target_oid (map fst q) -> delta = 0%Z) ->
  ValidQueue (if is_full then OrderMap.remove target_oid orders_map
              else OrderMap.add target_oid ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} : order) orders_map)
             (let '(new_q, _, _) := filter_and_shift_spec target_oid remove_qty is_full q delta start_pos in new_q)
             (bound + delta)%Z.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map bound target_oid target_ord remove_qty is_full delta start_pos Hval Hnodup Hfind Hqty Hfull Hdelta Hin_delta.
  - simpl. exact I.
  - simpl in Hval. destruct Hval as [Hpos [ord [Hfind_q Hrest]]].
    simpl in Hnodup. destruct Hnodup as [Hnotin Hnodup_rest].
    simpl. destruct (Z.eqb q_oid target_oid) eqn:Heq.
    + apply Z.eqb_eq in Heq. subst q_oid.
      assert (Hdelta_zero: delta = 0%Z).
      { apply Hin_delta. left. reflexivity. }
      subst delta. rewrite Z.add_0_r.
      rewrite Hfind in Hfind_q. injection Hfind_q as Heq_ord. subst ord.
      destruct is_full.
      * assert (Hremove: remove_qty = size target_ord) by (apply Hfull; reflexivity).
        subst remove_qty.
        specialize (IH orders_map (q_pos + size target_ord)%Z target_oid target_ord (size target_ord) true (- size target_ord)%Z q_pos Hrest Hnodup_rest Hfind Hqty Hfull).
        assert (Hdelta_new: (- size target_ord <= 0)%Z) by lia.
        assert (Hin_new: In target_oid (map fst rest) -> (- size target_ord = 0)%Z).
        { intro Hin. contradiction Hnotin. }
        specialize (IH Hdelta_new Hin_new).
        destruct (filter_and_shift_spec target_oid (size target_ord) true rest (- size target_ord) q_pos) as [[new_q fd] fs].
        simpl in *.
        replace (q_pos + size target_ord + - size target_ord)%Z with q_pos in IH by lia.
        subst bound. exact IH.
      * specialize (IH orders_map (q_pos + size target_ord)%Z target_oid target_ord remove_qty false (- remove_qty)%Z q_pos Hrest Hnodup_rest Hfind Hqty Hfull).
        assert (Hdelta_new: (- remove_qty <= 0)%Z) by lia.
        assert (Hin_new: In target_oid (map fst rest) -> (- remove_qty = 0)%Z).
        { intro Hin. contradiction Hnotin. }
        specialize (IH Hdelta_new Hin_new).
        destruct (filter_and_shift_spec target_oid remove_qty false rest (- remove_qty) q_pos) as [[new_q fd] fs].
        simpl in *. split; [subst bound; lia|].
        exists ({| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} : order).
        split.
        -- apply OrderMapFacts.add_eq_o. reflexivity.
        -- simpl size. replace (q_pos + (size target_ord - remove_qty))%Z with (q_pos + size target_ord + - remove_qty)%Z by lia.
           exact IH.
    + apply Z.eqb_neq in Heq.
      specialize (IH orders_map (q_pos + size ord)%Z target_oid target_ord remove_qty is_full delta start_pos Hrest Hnodup_rest Hfind Hqty Hfull Hdelta).
      assert (Hin_new: In target_oid (map fst rest) -> delta = 0%Z).
      { intro Hin. apply Hin_delta. right. exact Hin. }
      specialize (IH Hin_new).
      destruct (filter_and_shift_spec target_oid remove_qty is_full rest delta start_pos) as [[new_q fd] fs].
      simpl in *. split; [subst bound; lia|].
      exists ord. split.
      * destruct is_full.
        -- rewrite OrderMapFacts.remove_neq_o; auto.
        -- rewrite OrderMapFacts.add_neq_o; auto.
      * subst bound. replace (q_pos + delta + size ord)%Z with (q_pos + size ord + delta)%Z by lia. exact IH.
Qed.

(* [queue_volume_compat] states that if two order maps contain identical order entries
   for all order IDs present in queue q, then calculating the sum of volume over q
   yields identical values on both maps.
   Proof strategy: Induction on the queue list. The inductive step destructs the head
   order, rewrites the map lookup using the compatibility hypothesis, and applies IH. *)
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

(* [queue_volume_shift] asserts that if a target order ID is not present in queue q,
   then applying the order removal/shifting filter (which targets target_oid) has
   no effect on the total volume of the queue. *)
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


Module PriceMapFacts := FMapFacts.WFacts_fun Z_as_OT PriceMap.

Definition ValidLevel (orders_map : OrderMap.t order) (lvl : price_level) (lvl_price : Z) : Prop :=
  ValidQueue orders_map (rev lvl.(queue_rev)) 0 /\
  NoDup_OIDs (rev lvl.(queue_rev)) /\
  queue_volume orders_map (rev lvl.(queue_rev)) = lvl.(total_volume) /\
  (forall oid q_pos, In (oid, q_pos) (rev lvl.(queue_rev)) -> exists ord, OrderMap.find oid orders_map = Some ord /\ price ord = lvl_price).

Definition ValidBook (book : t) : Prop :=
  (forall price lvl, PriceMap.find price book.(bids) = Some lvl -> ValidLevel book.(orders) lvl price) /\
  (forall price lvl, PriceMap.find price book.(asks) = Some lvl -> ValidLevel book.(orders) lvl price).

Theorem empty_book_valid : ValidBook empty.
Proof.
  unfold ValidBook, empty; simpl.
  split; intros price lvl Hfind.
  - rewrite PriceMapFacts.empty_o in Hfind. discriminate.
  - rewrite PriceMapFacts.empty_o in Hfind. discriminate.
Qed.

Definition ValidMessage (book : t) (msg : message) : Prop :=
  (0 <= msg.(order_val).(size))%Z /\
  match msg.(event_type_val) with
  | ExecuteHidden => True
  | Submit => OrderMap.find msg.(order_val).(id) book.(orders) = None
  | _ => match get_target_order_details book msg with
         | (Some oid, qty, is_full) =>
             exists ord, OrderMap.find oid book.(orders) = Some ord /\
             (0 <= ord.(size))%Z /\
             match msg.(direction) with
             | Sell => exists lvl, PriceMap.find ord.(price) book.(asks) = Some lvl /\ In oid (map fst (rev lvl.(queue_rev))) /\
                                   (forall p l, PriceMap.find p book.(bids) = Some l -> ~ In oid (map fst (rev l.(queue_rev))))
             | Buy => exists lvl, PriceMap.find ord.(price) book.(bids) = Some lvl /\ In oid (map fst (rev lvl.(queue_rev))) /\
                                   (forall p l, PriceMap.find p book.(asks) = Some l -> ~ In oid (map fst (rev l.(queue_rev))))
             end
         | (None, _, _) => False
         end
  end.

Lemma in_queue_in_orders :
  forall (q : order_queue) (orders_map : OrderMap.t order) (bound : Z) (oid : Z),
  ValidQueue orders_map q bound ->
  In oid (map fst q) ->
  exists ord, OrderMap.find oid orders_map = Some ord.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map bound oid Hq Hin; simpl in *.
  - destruct Hin.
  - destruct Hq as [Hpos [q_ord [Hfind Hrest]]].
    destruct Hin as [Heq | Hin_rest].
    + subst oid. exists q_ord. exact Hfind.
    + exact (IH orders_map _ oid Hrest Hin_rest).
Qed.

Lemma ValidQueue_orders_add :
  forall (q : order_queue) (orders_map : OrderMap.t order) (oid : Z) (ord : order) (bound : Z),
  ~ In oid (map fst q) ->
  ValidQueue orders_map q bound ->
  ValidQueue (OrderMap.add oid ord orders_map) q bound.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros; simpl in *.
  - exact I.
  - destruct H0 as [Hbound [q_ord [Hmatch Hrest]]].
    assert (Hneq: oid <> q_oid) by auto.
    split; [exact Hbound|].
    exists q_ord.
    rewrite OrderMapFacts.add_neq_o by auto.
    split; [exact Hmatch|].
    assert (Hin: ~ In oid (map fst rest)).
      { intro Hin. apply H. right. exact Hin. }
      exact (IH orders_map oid ord _ Hin Hrest).
Qed.

Lemma queue_volume_orders_add :
  forall (q : order_queue) (orders_map : OrderMap.t order) (oid : Z) (ord : order),
  ~ In oid (map fst q) ->
  queue_volume (OrderMap.add oid ord orders_map) q = queue_volume orders_map q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros; simpl.
  - reflexivity.
  - simpl in H.
    assert (Hneq: oid <> q_oid) by auto.
    rewrite OrderMapFacts.add_neq_o by auto.
    destruct (OrderMap.find q_oid orders_map).
    + f_equal. apply IH. intro Hin; apply H; right; exact Hin.
    + apply IH. intro Hin; apply H; right; exact Hin.
Qed.

(* Generalized to any bound. The position of the appended element equals
   bound + queue_volume, which is the cumulative volume from the start. *)
Lemma ValidQueue_app_one :
  forall (q : order_queue) (orders_map : OrderMap.t order) (msg_id : Z) (msg_ord : order) (bound vol : Z),
  msg_id = id msg_ord ->
  ValidQueue orders_map q bound ->
  ~ In msg_id (map fst q) ->
  vol = (bound + queue_volume orders_map q)%Z ->
  ValidQueue (OrderMap.add msg_id msg_ord orders_map) (q ++ [(msg_id, vol)]) bound.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros orders_map msg_id msg_ord bound vol H_id Hval Hnot_in Hvol; simpl in *.
  - subst vol. rewrite Z.add_0_r. split; [lia|].
    exists msg_ord. split.
    + apply OrderMapFacts.add_eq_o. reflexivity.
    + simpl. exact I.
  - destruct Hval as [Hpos [q_ord [Hfind Hrest]]].
    split; [exact Hpos|].
    assert (Hneq: msg_id <> q_oid).
    { intro Heq. apply Hnot_in. left. symmetry. exact Heq. }
    exists q_ord. split.
    + rewrite OrderMapFacts.add_neq_o by auto. exact Hfind.
    + subst vol. rewrite Hfind.
      assert (Hnotin_rest: ~ In msg_id (map fst rest)).
      { intro Hin. apply Hnot_in. right. exact Hin. }
      apply (IH orders_map msg_id msg_ord (q_pos + size q_ord)%Z
               (bound + (size q_ord + queue_volume orders_map rest))%Z
               H_id Hrest Hnotin_rest).
      lia.
Qed.

Lemma queue_volume_app :
  forall (q1 q2 : order_queue) (orders_map : OrderMap.t order),
  queue_volume orders_map (q1 ++ q2) = (queue_volume orders_map q1 + queue_volume orders_map q2)%Z.
Proof.
  induction q1 as [| [q_oid q_pos] rest IH]; intros; simpl.
  - lia.
  - destruct (OrderMap.find q_oid orders_map).
    + rewrite (IH q2 orders_map). lia.
    + exact (IH q2 orders_map).
Qed.

Lemma NoDup_OIDs_app :
  forall (q1 q2 : order_queue),
  NoDup_OIDs q1 ->
  NoDup_OIDs q2 ->
  (forall x, In x (map fst q1) -> ~ In x (map fst q2)) ->
  NoDup_OIDs (q1 ++ q2).
Proof.
  induction q1 as [| [q_oid q_pos] rest IH]; intros q2 Hq1 Hq2 Hdisj; simpl in *.
  - exact Hq2.
  - destruct Hq1 as [Hnot_in Hrest].
    split.
    + intro Hin.
      rewrite map_app in Hin.
      apply in_app_or in Hin.
      destruct Hin as [Hin1 | Hin2].
      * apply Hnot_in. exact Hin1.
      * apply (Hdisj q_oid); auto.
    + apply IH.
      * exact Hrest.
      * exact Hq2.
      * intros x Hinx. apply (Hdisj x). right. exact Hinx.
Qed.

Lemma filter_and_shift_spec_in_subset :
  forall (q : order_queue) (oid remove_qty : Z) (is_full : bool) (delta start_pos : Z) (x : Z),
  In x (map fst (let '(new_q, _, _) := filter_and_shift_spec oid remove_qty is_full q delta start_pos in new_q)) ->
  In x (map fst q).
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros oid remove_qty is_full delta start_pos x Hin.
  - simpl in Hin. contradiction.
  - simpl in Hin. destruct (Z.eqb q_oid oid) eqn:Heq.
    + destruct (filter_and_shift_spec oid remove_qty is_full rest (- remove_qty)%Z q_pos) as [[rest_new r_fd] r_fs] eqn:Hrest.
      destruct is_full.
      * simpl in Hin. right. eapply IH. rewrite Hrest. exact Hin.
      * simpl in Hin. destruct Hin as [Heq_x | Hin_rest].
        -- left. exact Heq_x.
        -- right. eapply IH. rewrite Hrest. exact Hin_rest.
    + destruct (filter_and_shift_spec oid remove_qty is_full rest delta start_pos) as [[rest_new r_fd] r_fs] eqn:Hrest.
      simpl in Hin. destruct Hin as [Heq_x | Hin_rest].
      * left. exact Heq_x.
      * right. eapply IH. rewrite Hrest. exact Hin_rest.
Qed.

Lemma filter_and_shift_nodup :
  forall (q new_q : order_queue) (target_oid remove_qty : Z) (is_full : bool) (delta start_pos fd fs : Z),
  filter_and_shift_spec target_oid remove_qty is_full q delta start_pos = (new_q, fd, fs) ->
  NoDup_OIDs q ->
  NoDup_OIDs new_q.
Proof.
  induction q as [| [q_oid q_pos] rest IH]; intros new_q target_oid remove_qty is_full delta start_pos fd fs Hspec Hnodup.
  - simpl in Hspec. injection Hspec as Hnew_q Hfd Hfs. subst new_q. exact Hnodup.
  - simpl in Hnodup. destruct Hnodup as [Hnotin Hnodup_rest].
    simpl in Hspec. destruct (Z.eqb q_oid target_oid) eqn:Heq.
    + destruct (filter_and_shift_spec target_oid remove_qty is_full rest (- remove_qty)%Z q_pos) as [[rest_new r_fd] r_fs] eqn:Hrest_spec.
      destruct is_full.
      * injection Hspec as Hnew_q Hfd Hfs. subst new_q.
        eapply IH; eauto.
      * injection Hspec as Hnew_q Hfd Hfs. subst new_q.
        simpl. split.
        -- intro Hin. apply Hnotin.
           pose proof (filter_and_shift_spec_in_subset rest target_oid remove_qty false (- remove_qty)%Z q_pos q_oid) as Hsub.
           rewrite Hrest_spec in Hsub. apply Hsub. exact Hin.
        -- eapply IH; eauto.
    + destruct (filter_and_shift_spec target_oid remove_qty is_full rest delta start_pos) as [[rest_new r_fd] r_fs] eqn:Hrest_spec.
      injection Hspec as Hnew_q Hfd Hfs. subst new_q.
      simpl. split.
      * intro Hin. apply Hnotin.
        pose proof (filter_and_shift_spec_in_subset rest target_oid remove_qty is_full delta start_pos q_oid) as Hsub.
        rewrite Hrest_spec in Hsub. apply Hsub. exact Hin.
      * eapply IH; eauto.
Qed.

Lemma filter_and_shift_volume :
  forall (q new_q : order_queue) (orders_map : OrderMap.t order) (target_oid remove_qty : Z) (is_full : bool) (target_ord : order) (delta start_pos fd fs : Z),
  filter_and_shift_spec target_oid remove_qty is_full q delta start_pos = (new_q, fd, fs) ->
  NoDup_OIDs q ->
  OrderMap.find target_oid orders_map = Some target_ord ->
  (0 <= remove_qty <= size target_ord)%Z ->
  (is_full = true -> remove_qty = size target_ord) ->
  In target_oid (map fst q) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  queue_volume new_orders new_q = (queue_volume orders_map q - remove_qty)%Z.
Proof.
  intros q new_q orders_map target_oid remove_qty is_full target_ord delta start_pos fd fs Hspec Hnodup Hfind Hqty Hfull Hin new_orders.
  pose proof (queue_volume_filter_spec q orders_map target_oid target_ord remove_qty is_full delta start_pos Hin Hnodup Hfind Hqty Hfull) as Hvol_spec.
  rewrite Hspec in Hvol_spec.
  exact Hvol_spec.
Qed.

Lemma apply_queue_reduction_valid :
  forall (orders_map : OrderMap.t order) (lvl : price_level) (lvl_price target_oid : Z) (remove_qty : Z) (is_full : bool) (target_ord : order),
  ValidLevel orders_map lvl lvl_price ->
  OrderMap.find target_oid orders_map = Some target_ord ->
  (0 <= remove_qty <= size target_ord)%Z ->
  (is_full = true -> remove_qty = size target_ord) ->
  In target_oid (map fst (rev (queue_rev lvl))) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  let '(new_lvl, _, _) := apply_queue_reduction target_oid remove_qty lvl is_full in
  ValidLevel new_orders new_lvl lvl_price.
Proof.
  intros orders_map lvl lvl_price target_oid remove_qty is_full target_ord Hlvl Hfind Hqty Hfull Hin new_orders.
  unfold apply_queue_reduction.
  destruct Hlvl as [Hq [Hnodup [Hvol Hprice]]].
  pose proof (ValidQueue_filter_spec (rev (queue_rev lvl)) orders_map 0 target_oid target_ord remove_qty is_full 0%Z 0%Z Hq Hnodup Hfind Hqty Hfull) as Hfilter.
  assert (Hdelta: (0 <= 0)%Z) by lia.
  assert (Hdelta_in: In target_oid (map fst (rev (queue_rev lvl))) -> (0 = 0)%Z) by auto.
  specialize (Hfilter Hdelta Hdelta_in).
  pose proof (filter_and_shift_equiv (rev (queue_rev lvl)) target_oid remove_qty is_full [] 0%Z 0%Z) as Hequiv.
  unfold apply_queue_reduction, cancel_queue.
  rewrite Hequiv.
  destruct (filter_and_shift_spec target_oid remove_qty is_full (rev (queue_rev lvl)) 0%Z 0%Z) as [[new_q fd] fs] eqn:Hspec.
  rewrite app_nil_r.
  change (ValidLevel new_orders {| total_volume := (total_volume lvl - remove_qty)%Z; queue_rev := rev new_q |} lvl_price).
  unfold ValidLevel.
  simpl.
  split; [|split; [|split]].
  - rewrite rev_involutive. rewrite Z.add_0_r in Hfilter. exact Hfilter.
  - rewrite rev_involutive. eapply filter_and_shift_nodup; eauto.
  - rewrite <- Hvol. rewrite rev_involutive with (l := new_q). eapply filter_and_shift_volume; eauto.
  - intros oid q_pos Hin_new.
    rewrite rev_involutive in Hin_new.
    assert (Hin_old_map: In oid (map fst (rev (queue_rev lvl)))).
    { apply in_map with (f := fst) in Hin_new.
      eapply filter_and_shift_spec_in_subset.
      rewrite Hspec. exact Hin_new. }
    apply in_map_iff in Hin_old_map.
    destruct Hin_old_map as [[oid_old q_pos_old] [Heq_oid Hin_old]].
    simpl in Heq_oid. subst oid_old.
    destruct (Hprice oid q_pos_old Hin_old) as [ord [Hfind_old Hprice_eq]].
    destruct (Z.eq_dec oid target_oid) as [Heq | Hneq].
    + subst oid.
      rewrite Hfind in Hfind_old. injection Hfind_old as Heq_ord. subst ord.
      destruct is_full.
      * pose proof (in_queue_in_orders _ _ _ target_oid Hfilter) as Htarget_in_new.
        assert (Htarget_map: In target_oid (map fst new_q)).
        { apply in_map with (f := fst) in Hin_new. exact Hin_new. }
        specialize (Htarget_in_new Htarget_map).
        destruct Htarget_in_new as [new_ord Hfind_new].
        subst new_orders. rewrite OrderMapFacts.remove_eq_o in Hfind_new by reflexivity. discriminate Hfind_new.
      * subst new_orders. rewrite OrderMapFacts.add_eq_o by reflexivity.
        exists {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |}.
        split; [reflexivity|exact Hprice_eq].
    + exists ord. split; [|exact Hprice_eq].
      assert (Hneq': target_oid <> oid) by auto.
      destruct is_full; subst new_orders.
      * rewrite OrderMapFacts.remove_neq_o by exact Hneq'. exact Hfind_old.
      * rewrite OrderMapFacts.add_neq_o by exact Hneq'. exact Hfind_old.
Qed.

Lemma get_target_order_details_qty_valid :
  forall (book : t) (msg : message) (target_oid : Z) (remove_qty : Z) (is_full : bool) (ord : order),
  get_target_order_details book msg = (Some target_oid, remove_qty, is_full) ->
  OrderMap.find target_oid (orders book) = Some ord ->
  (0 <= msg.(order_val).(size))%Z ->
  (0 <= size ord)%Z ->
  (0 <= remove_qty <= size ord)%Z /\ (is_full = true -> remove_qty = size ord).
Proof.
  intros book msg target_oid remove_qty is_full ord Hdet Hfind Hsize Hsize_ord.
  unfold get_target_order_details in Hdet.
  destruct (OrderMap.find (id (order_val msg)) (orders book)) as [target_order|] eqn:Hfind_msg.
  - injection Hdet as Heq_oid Heq_qty Heq_full.
    subst target_oid. rewrite Hfind in Hfind_msg. injection Hfind_msg as Heq_ord. subst target_order.
    subst.
    destruct (event_type_val msg) eqn:Hevent.
    + (* Unknown *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* Submit *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* Cancel *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* Delete *)
      simpl in *. split; auto; try lia.
    + (* ExecuteVisible *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* ExecuteHidden *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* CrossTrade *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + (* TradingHalt *)
      destruct (Z.leb (size ord) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
  - destruct (OrderMap.find (Z.opp (price (order_val msg))) (orders book)) as [target_order|] eqn:Hfind_anon.
    + injection Hdet as Heq_oid Heq_qty Heq_full.
      subst.
      rewrite Hfind in Hfind_anon. injection Hfind_anon as Heq_ord. subst.
      destruct (Z.leb (size target_order) (size (order_val msg))) eqn:Hleb; simpl in *.
      * apply Zle_bool_imp_le in Hleb. split; auto; lia.
      * apply Z.leb_gt in Hleb. split; auto; lia.
    + discriminate.
Qed.

Lemma ValidQueue_other :
  forall (orders_map : OrderMap.t order) q (target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool) bound,
  ValidQueue orders_map q bound ->
  ~ In target_oid (map fst q) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  ValidQueue new_orders q bound.
Proof.
  intros orders_map q target_oid target_ord remove_qty is_full.
  induction q as [| (oid, pos) rest IH]; intros bound Hq Hnotin new_orders.
  - exact I.
  - simpl in *. destruct Hq as [Hpos [ord [Hfind Hrest]]].
    split; [exact Hpos|].
    assert (Hneq : target_oid <> oid).
    { intro Heq. apply Hnotin. left. symmetry. exact Heq. }
    exists ord.
    split.
    + destruct is_full.
      * assert (Hfind_new : OrderMap.find oid new_orders = Some ord).
        { subst new_orders. rewrite OrderMapFacts.remove_neq_o by exact Hneq. exact Hfind. }
        exact Hfind_new.
      * assert (Hfind_new : OrderMap.find oid new_orders = Some ord).
        { subst new_orders. rewrite OrderMapFacts.add_neq_o by exact Hneq. exact Hfind. }
        exact Hfind_new.
    + apply IH.
      * exact Hrest.
      * intro H. apply Hnotin. right. exact H.
Qed.

Lemma queue_volume_other :
  forall (orders_map : OrderMap.t order) q (target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool),
  ~ In target_oid (map fst q) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  queue_volume new_orders q = queue_volume orders_map q.
Proof.
  intros orders_map q target_oid target_ord remove_qty is_full.
  induction q as [| (oid, pos) rest IH]; intros Hnotin new_orders.
  - reflexivity.
  - simpl in *.
    assert (Hneq : target_oid <> oid).
    { intro Heq. apply Hnotin. left. symmetry. exact Heq. }
    assert (Hfind_eq : OrderMap.find oid new_orders = OrderMap.find oid orders_map).
    { subst new_orders. destruct is_full.
      - apply OrderMapFacts.remove_neq_o. exact Hneq.
      - apply OrderMapFacts.add_neq_o. exact Hneq. }
    rewrite Hfind_eq.
    destruct (OrderMap.find oid orders_map) as [ord|].
    + f_equal. apply IH. intro H. apply Hnotin. right. exact H.
    + apply IH. intro H. apply Hnotin. right. exact H.
Qed.

Lemma ValidLevel_other :
  forall (orders_map : OrderMap.t order) (lvl : price_level) (lvl_price target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool),
  ValidLevel orders_map lvl lvl_price ->
  ~ In target_oid (map fst (rev (queue_rev lvl))) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  ValidLevel new_orders lvl lvl_price.
Proof.
  intros orders_map lvl lvl_price target_oid target_ord remove_qty is_full Hlvl Hnotin new_orders.
  unfold ValidLevel in *.
  destruct Hlvl as [Hq [Hnodup [Hvol Hprice]]].
  split; [|split; [|split]].
  - apply (ValidQueue_other _ _ target_oid target_ord remove_qty is_full 0); auto.
  - exact Hnodup.
  - pose proof (queue_volume_other orders_map (rev (queue_rev lvl)) target_oid target_ord remove_qty is_full Hnotin) as Hvol_other.
    fold new_orders in Hvol_other.
    rewrite Hvol_other.
    exact Hvol.
  - intros oid q_pos Hin.
    destruct (Hprice oid q_pos Hin) as [ord [Hfind Hprice_eq]].
    exists ord. split; [|exact Hprice_eq].
    assert (Hneq: target_oid <> oid).
    { intro Heq. apply Hnotin. subst oid. apply in_map with (f := fst) in Hin. exact Hin. }
    destruct is_full; subst new_orders.
    + rewrite OrderMapFacts.remove_neq_o; [exact Hfind|exact Hneq].
    + rewrite OrderMapFacts.add_neq_o; [exact Hfind|exact Hneq].
Qed.

Lemma level_other_valid :
  forall (orders_map : OrderMap.t order) (lvl : price_level) (lvl_price target_oid : Z) (target_ord : order) (remove_qty : Z) (is_full : bool),
  ValidLevel orders_map lvl lvl_price ->
  ~ In target_oid (map fst (rev (queue_rev lvl))) ->
  let new_orders := if is_full then OrderMap.remove target_oid orders_map else OrderMap.add target_oid {| id := target_oid; size := (size target_ord - remove_qty)%Z; price := price target_ord |} orders_map in
  ValidLevel new_orders lvl lvl_price.
Proof.
  intros orders_map lvl lvl_price target_oid target_ord remove_qty is_full Hlvl Hnotin.
  apply ValidLevel_other; assumption.
Qed.



Lemma reduce_liquidity_valid :
  forall (book : t) (msg : message),
  ValidBook book ->
  ValidMessage book msg ->
  event_type_val msg <> Submit ->
  let '(new_book, _) := reduce_liquidity book msg in
  ValidBook new_book.
Proof.
  intros book msg Hbook Hmsg Hnot_submit.
  destruct (reduce_liquidity book msg) as [new_book delta_rec] eqn:Hred.
  unfold reduce_liquidity in Hred.
  destruct (event_type_val msg) eqn:Hevent.
  - (* Unknown *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
  - (* Submit *) contradiction Hnot_submit; reflexivity.
  - (* Cancel *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
  - (* Delete *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
  - (* ExecuteVisible *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
  - (* ExecuteHidden *)
    inversion Hred; subst; exact Hbook.
  - (* CrossTrade *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
  - (* TradingHalt *)
    destruct (get_target_order_details book msg) as [[target_oid_opt remove_qty] is_full] eqn:Htarget.
    destruct target_oid_opt as [target_oid|].
    + (* Some *)
      destruct (OrderMap.find target_oid (orders book)) as [target_ord|] eqn:Hfind.
      * pose proof (get_target_order_details_qty_valid book msg target_oid remove_qty is_full target_ord Htarget Hfind) as Hvalid_qty.
        unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg.
        destruct Hmsg as [Hmsg_size [ord_m [Hfind_m [Hord_size Hside]]]].
        rewrite Hfind in Hfind_m; injection Hfind_m as Heq_ord; subst ord_m.
        assert (Hqty_bounds : (0 <= remove_qty <= size target_ord)%Z /\ (is_full = true -> remove_qty = size target_ord)) by (apply Hvalid_qty; lia).
        destruct Hqty_bounds as [Hqty_range Hfull_eq].
        destruct (direction msg) eqn:Hdir;
        [ destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_asks]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hbids (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [bids] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [bids] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ]
          | intros p l Hp;
            cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_asks with (p:=p) (l:=l); exact Hp ]
        | destruct Hside as [lvl [Hfind_lvl [Hin_lvl Hnot_in_bids]]];
          destruct Hbook as [Hbids Hasks];
          pose proof (Hasks (price target_ord) lvl Hfind_lvl) as Hlvl_valid;
          pose proof (apply_queue_reduction_valid (orders book) lvl (price target_ord) target_oid remove_qty is_full target_ord Hlvl_valid Hfind Hqty_range Hfull_eq Hin_lvl) as Hred_valid;
          destruct (apply_queue_reduction target_oid remove_qty lvl is_full) as [[new_level d] sp] eqn:Happ;
          rewrite Hfind_lvl in Hred; cbn in Hred; rewrite Happ in Hred; cbn in Hred;
          injection Hred as Heq_nb Heq_dt; subst new_book;
          unfold ValidBook; split;
          [ intros p l Hp;
            cbn [orders]; pose proof (Hbids p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
            apply Hnot_in_bids with (p:=p) (l:=l); exact Hp
          | intros p l Hp;
            destruct (Z.eqb p (price target_ord)) eqn:Heq_p;
            [ apply Z.eqb_eq in Heq_p; subst p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks orders] in *; rewrite PriceMapFacts.add_eq_o in Hp by reflexivity; injection Hp as Heq_l; subst l; exact Hred_valid
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_eq_o in Hp by reflexivity; discriminate ]
            | apply Z.eqb_neq in Heq_p;
              destruct (Z.gtb (total_volume new_level) 0 || negb (queue_is_empty (queue_rev new_level)));
              [ cbn [asks] in Hp; rewrite PriceMapFacts.add_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2
              | cbn [asks] in Hp; rewrite PriceMapFacts.remove_neq_o in Hp by auto;
                cbn [orders]; pose proof (Hasks p l Hp) as Hl_valid2; apply level_other_valid; [exact Hl_valid2|];
                intro Hin; apply in_map_iff in Hin; destruct Hin as [[oid q_pos] [Heq_oid Hin_q]]; simpl in Heq_oid; subst oid;
                destruct Hl_valid2 as [_ [_ [_ Hprice]]]; destruct (Hprice target_oid q_pos Hin_q) as [ord [Hfind_ord Heq_p2]];
                rewrite Hfind in Hfind_ord; injection Hfind_ord as Heq_ord; subst ord; apply Heq_p; symmetry; exact Heq_p2 ] ] ] ] .
      * injection Hred as Heq_nb Heq_dt; subst new_book; exact Hbook.
    + (* None *)
      inversion Hred; subst. unfold ValidMessage in Hmsg. rewrite Hevent in Hmsg. rewrite Htarget in Hmsg. destruct Hmsg as [_ []].
Qed.

Lemma process_initial_order_valid :
  forall (book : t) (msg : message),
  ValidBook book ->
  ValidMessage book msg ->
  event_type_val msg = Submit ->
  ValidBook (process_initial_order book msg).
Proof.
  intros book msg Hbook Hmsg Hsubmit.
  unfold process_initial_order.
  unfold ValidMessage in Hmsg. rewrite Hsubmit in Hmsg.
  destruct Hmsg as [Hsize Hnotin_orders].
  destruct Hbook as [Hbids Hasks].
  destruct (direction msg) eqn:Hdir; simpl.
  - (* Buy *)
    split; simpl.
    + intros p lvl Hp.
      destruct (Z.eqb p (price (order_val msg))) eqn:Heq_p.
      * apply Z.eqb_eq in Heq_p. subst p.
        rewrite PriceMapFacts.add_eq_o in Hp by reflexivity. injection Hp as Heq_l. subst lvl.
        destruct (PriceMap.find (price (order_val msg)) (bids book)) as [old_l|] eqn:Hfind_old.
        -- pose proof (Hbids (price (order_val msg)) old_l Hfind_old) as Hvalid_old.
           unfold ValidLevel in *. destruct Hvalid_old as [Hq [Hnodup [Hvol Hprice]]].
           split; [|split; [|split]].
           ++ simpl. apply ValidQueue_app_one.
              ** reflexivity.
              ** exact Hq.
              ** intro Hin. pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
              ** lia.
           ++ simpl. apply NoDup_OIDs_app.
              ** exact Hnodup.
              ** simpl. split; auto.
              ** intros x Hin. intro Hin2. simpl in Hin2. destruct Hin2 as [Heq|[]]. subst x.
                 pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
           ++ simpl. rewrite queue_volume_app. simpl.
              rewrite queue_volume_orders_add.
              ** rewrite OrderMapFacts.add_eq_o by reflexivity. rewrite Hvol. lia.
              ** intro Hin. pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
           ++ intros oid q_pos Hin. simpl in Hin. apply in_app_iff in Hin. destruct Hin as [Hin | Hin].
              ** destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p]].
                 exists ord_ex. split; [|exact Heq_p].
                 rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
                 intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
              ** simpl in Hin. destruct Hin as [Heq | []]. inversion Heq; subst.
                 exists (order_val msg). split; [|reflexivity].
                 apply OrderMapFacts.add_eq_o. reflexivity.
        -- unfold ValidLevel. simpl. split; [|split; [|split]].
           ++ split; [reflexivity|]. exists (order_val msg). split.
              ** apply OrderMapFacts.add_eq_o. reflexivity.
              ** exact I.
           ++ split; [intro H; contradiction|exact I].
           ++ rewrite OrderMapFacts.add_eq_o by reflexivity. simpl. lia.
           ++ intros oid q_pos Hin. simpl in Hin. destruct Hin as [Heq | []]. inversion Heq; subst.
              exists (order_val msg). split; [|reflexivity].
              apply OrderMapFacts.add_eq_o. reflexivity.
      * apply Z.eqb_neq in Heq_p.
        rewrite PriceMapFacts.add_neq_o in Hp by auto.
        pose proof (Hbids p lvl Hp) as Hvalid_lvl.
        unfold ValidLevel in *. destruct Hvalid_lvl as [Hq [Hnodup [Hvol Hprice]]].
        split; [|split; [|split]].
        -- apply ValidQueue_orders_add; [|exact Hq]. intro Hin. pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]. rewrite Hnotin_orders in Hf. discriminate.
        -- exact Hnodup.
        -- rewrite queue_volume_orders_add; [|intro Hin; pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]; rewrite Hnotin_orders in Hf; discriminate]. exact Hvol.
        -- intros oid q_pos Hin. destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p2]].
           exists ord_ex. split; [|exact Heq_p2].
           rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
           intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
    + intros p lvl Hp.
      pose proof (Hasks p lvl Hp) as Hvalid_lvl.
      unfold ValidLevel in *. destruct Hvalid_lvl as [Hq [Hnodup [Hvol Hprice]]].
      split; [|split; [|split]].
      * apply ValidQueue_orders_add; [|exact Hq]. intro Hin. pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]. rewrite Hnotin_orders in Hf. discriminate.
      * exact Hnodup.
      * rewrite queue_volume_orders_add; [|intro Hin; pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]; rewrite Hnotin_orders in Hf; discriminate]. exact Hvol.
      * intros oid q_pos Hin. destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p2]].
        exists ord_ex. split; [|exact Heq_p2].
        rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
        intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
  - (* Sell *)
    split; simpl.
    + intros p lvl Hp.
      pose proof (Hbids p lvl Hp) as Hvalid_lvl.
      unfold ValidLevel in *. destruct Hvalid_lvl as [Hq [Hnodup [Hvol Hprice]]].
      split; [|split; [|split]].
      * apply ValidQueue_orders_add; [|exact Hq]. intro Hin. pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]. rewrite Hnotin_orders in Hf. discriminate.
      * exact Hnodup.
      * rewrite queue_volume_orders_add; [|intro Hin; pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]; rewrite Hnotin_orders in Hf; discriminate]. exact Hvol.
      * intros oid q_pos Hin. destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p2]].
        exists ord_ex. split; [|exact Heq_p2].
        rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
        intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
    + intros p lvl Hp.
      destruct (Z.eqb p (price (order_val msg))) eqn:Heq_p.
      * apply Z.eqb_eq in Heq_p. subst p.
        rewrite PriceMapFacts.add_eq_o in Hp by reflexivity. injection Hp as Heq_l. subst lvl.
        destruct (PriceMap.find (price (order_val msg)) (asks book)) as [old_l|] eqn:Hfind_old.
        -- pose proof (Hasks (price (order_val msg)) old_l Hfind_old) as Hvalid_old.
           unfold ValidLevel in *. destruct Hvalid_old as [Hq [Hnodup [Hvol Hprice]]].
           split; [|split; [|split]].
           ++ simpl. apply ValidQueue_app_one.
              ** reflexivity.
              ** exact Hq.
              ** intro Hin. pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
              ** lia.
           ++ simpl. apply NoDup_OIDs_app.
              ** exact Hnodup.
              ** simpl. split; auto.
              ** intros x Hin. intro Hin2. simpl in Hin2. destruct Hin2 as [Heq|[]]. subst x.
                 pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
           ++ simpl. rewrite queue_volume_app. simpl.
              rewrite queue_volume_orders_add.
              ** rewrite OrderMapFacts.add_eq_o by reflexivity. rewrite Hvol. lia.
              ** intro Hin. pose proof (in_queue_in_orders (rev (queue_rev old_l)) (orders book) 0%Z (id (order_val msg)) Hq Hin) as [ord_ex Hfind_ex].
                 rewrite Hnotin_orders in Hfind_ex. discriminate.
           ++ intros oid q_pos Hin. simpl in Hin. apply in_app_iff in Hin. destruct Hin as [Hin | Hin].
              ** destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p]].
                 exists ord_ex. split; [|exact Heq_p].
                 rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
                 intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
              ** simpl in Hin. destruct Hin as [Heq | []]. inversion Heq; subst.
                 exists (order_val msg). split; [|reflexivity].
                 apply OrderMapFacts.add_eq_o. reflexivity.
        -- unfold ValidLevel. simpl. split; [|split; [|split]].
           ++ split; [reflexivity|]. exists (order_val msg). split.
              ** apply OrderMapFacts.add_eq_o. reflexivity.
              ** exact I.
           ++ split; [intro H; contradiction|exact I].
           ++ rewrite OrderMapFacts.add_eq_o by reflexivity. simpl. lia.
           ++ intros oid q_pos Hin. simpl in Hin. destruct Hin as [Heq | []]. inversion Heq; subst.
              exists (order_val msg). split; [|reflexivity].
              apply OrderMapFacts.add_eq_o. reflexivity.
      * apply Z.eqb_neq in Heq_p.
        rewrite PriceMapFacts.add_neq_o in Hp by auto.
        pose proof (Hasks p lvl Hp) as Hvalid_lvl.
        unfold ValidLevel in *. destruct Hvalid_lvl as [Hq [Hnodup [Hvol Hprice]]].
        split; [|split; [|split]].
        -- apply ValidQueue_orders_add; [|exact Hq]. intro Hin. pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]. rewrite Hnotin_orders in Hf. discriminate.
        -- exact Hnodup.
        -- rewrite queue_volume_orders_add; [|intro Hin; pose proof (in_queue_in_orders _ _ _ _ Hq Hin) as [? Hf]; rewrite Hnotin_orders in Hf; discriminate]. exact Hvol.
        -- intros oid q_pos Hin. destruct (Hprice oid q_pos Hin) as [ord_ex [Hfind_ord Heq_p2]].
           exists ord_ex. split; [|exact Heq_p2].
           rewrite OrderMapFacts.add_neq_o; [exact Hfind_ord|].
           intro Heq. subst oid. rewrite Hnotin_orders in Hfind_ord. discriminate.
Qed.

Theorem process_message_valid :
  forall (book : t) (msg : message),
  ValidBook book ->
  ValidMessage book msg ->
  let '(new_book, _) := process_message book msg in
  ValidBook new_book.
Proof.
  intros book msg Hbook Hmsg.
  unfold process_message.
  destruct (event_type_val msg) eqn:Hevent; try exact Hbook.
  - (* Submit *)
    apply process_initial_order_valid; auto.
  - (* Cancel *)
    assert (Hns : event_type_val msg <> Submit) by congruence.
    generalize (reduce_liquidity_valid book msg Hbook Hmsg Hns).
    destruct (reduce_liquidity book msg) as [b q].
    intros Hrlv. exact Hrlv.
  - (* Delete *)
    assert (Hns : event_type_val msg <> Submit) by congruence.
    generalize (reduce_liquidity_valid book msg Hbook Hmsg Hns).
    destruct (reduce_liquidity book msg) as [b q].
    intros Hrlv. exact Hrlv.
  - (* ExecuteVisible *)
    assert (Hns : event_type_val msg <> Submit) by congruence.
    generalize (reduce_liquidity_valid book msg Hbook Hmsg Hns).
    destruct (reduce_liquidity book msg) as [b q].
    intros Hrlv. exact Hrlv.
  - (* ExecuteHidden *)
    assert (Hns : event_type_val msg <> Submit) by congruence.
    generalize (reduce_liquidity_valid book msg Hbook Hmsg Hns).
    destruct (reduce_liquidity book msg) as [b q].
    intros Hrlv. exact Hrlv.
Qed.
