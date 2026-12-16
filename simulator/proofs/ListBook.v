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

