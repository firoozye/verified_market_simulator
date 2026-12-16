From Coq Require Import ZArith List.
Require Import proofs.Models.
Require Import proofs.MachineInt.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.ListBook.

(* The matching engine over size-augmented tree queues.
   This is the engine that is extracted. It mirrors MarketBook.process_message
   definition for definition, with the list queue replaced by SizeAugmentedQueue.
   TreeRefinement.v proves that it refines the list engine. *)

Record tree_level : Type := {
  tl_volume : Z;
  tl_queue : SizeAugmentedQueue.t
}.

Record tree_book : Type := {
  tb_orders : ListBook.OrderMap.t Models.order;
  tb_bids : ListBook.PriceMap.t tree_level;
  tb_asks : ListBook.PriceMap.t tree_level
}.

Definition tree_empty : tree_book := {|
  tb_orders := ListBook.OrderMap.empty Models.order;
  tb_bids := ListBook.PriceMap.empty tree_level;
  tb_asks := ListBook.PriceMap.empty tree_level
|}.

Definition tree_get_next_queue_position (book : tree_book) (price : Z) (dir : side) : Z :=
  let map := match dir with
  | Sell => book.(tb_asks)
  | Buy => book.(tb_bids)
  end in
  match ListBook.PriceMap.find price map with
  | None => 0%Z
  | Some l => l.(tl_volume)
  end.

Definition tree_apply_queue_reduction (oid : Z) (remove_qty : Z) (old_level : tree_level) (is_full_remove : bool) : (tree_level * Z * Z) :=
  let '(new_queue, delta, start_pos) := SizeAugmentedQueue.cancel oid remove_qty is_full_remove old_level.(tl_queue) in
  let new_total_volume := (old_level.(tl_volume) - remove_qty)%Z in
  ({| tl_volume := new_total_volume; tl_queue := new_queue |}, delta, start_pos).

Definition tree_get_target_order_details (book : tree_book) (msg : message) : (option Z * Z * bool) :=
  match ListBook.OrderMap.find msg.(order_val).(id) book.(tb_orders) with
  | Some target_order =>
      let is_full_remove := match msg.(event_type_val) with
                            | Delete => true
                            | _ => Z.leb target_order.(size) msg.(order_val).(size)
                            end in
      let qty := if is_full_remove then target_order.(size) else msg.(order_val).(size) in
      (Some msg.(order_val).(id), qty, is_full_remove)
  | None =>
      let anon_id := Z.opp msg.(order_val).(price) in
      match ListBook.OrderMap.find anon_id book.(tb_orders) with
      | Some target_order =>
          let is_full_remove := Z.leb target_order.(size) msg.(order_val).(size) in
          let qty := if is_full_remove then target_order.(size) else msg.(order_val).(size) in
          (Some anon_id, qty, is_full_remove)
      | None =>
          (None, msg.(order_val).(size), false)
      end
  end.

(* Reduce the target order inside the level at [level_price] of one side. *)
Definition tree_update_side (oid : Z) (remove_qty : Z) (is_full_remove : bool) (level_price : Z)
                            (map : ListBook.PriceMap.t tree_level) : (ListBook.PriceMap.t tree_level * Z * Z) :=
  match ListBook.PriceMap.find level_price map with
  | None => (map, 0%Z, 0%Z)
  | Some old_level =>
      let '(new_level, delta, start_pos) := tree_apply_queue_reduction oid remove_qty old_level is_full_remove in
      let new_map :=
        if (Z.gtb new_level.(tl_volume) 0%Z) || negb (SizeAugmentedQueue.is_empty new_level.(tl_queue)) then
          ListBook.PriceMap.add level_price new_level map
        else
          ListBook.PriceMap.remove level_price map
      in
      (new_map, delta, start_pos)
  end.

Definition tree_reduce_liquidity (book : tree_book) (msg : message) : (tree_book * queue_position_delta) :=
  match msg.(event_type_val) with
  | ExecuteHidden => (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |})
  | _ =>
    let '(target_order_id_opt, remove_qty, is_full_remove) := tree_get_target_order_details book msg in
    match target_order_id_opt with
  | None =>
      let target_map := match msg.(direction) with | Sell => book.(tb_asks) | Buy => book.(tb_bids) end in
      let visible_level_opt := ListBook.PriceMap.find msg.(order_val).(price) target_map in
      let total_visible_size := match visible_level_opt with | Some l => l.(tl_volume) | None => 0%Z end in
      if Z.gtb total_visible_size 0%Z then
        match visible_level_opt with
        | None =>
            (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := total_visible_size |})
        | Some level =>
            let new_volume := Z.max 0%Z (level.(tl_volume) - remove_qty)%Z in
            let new_map :=
              if (Z.eqb new_volume 0%Z) && (SizeAugmentedQueue.is_empty level.(tl_queue)) then
                ListBook.PriceMap.remove msg.(order_val).(price) target_map
              else
                ListBook.PriceMap.add msg.(order_val).(price) {| tl_volume := new_volume; tl_queue := level.(tl_queue) |} target_map
            in
            let new_book := match msg.(direction) with
              | Sell => {| tb_orders := book.(tb_orders); tb_bids := book.(tb_bids); tb_asks := new_map |}
              | Buy => {| tb_orders := book.(tb_orders); tb_bids := new_map; tb_asks := book.(tb_asks) |}
            end in
            (new_book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := Z.opp remove_qty; start_queue_position := 0%Z |})
        end
      else
        (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := total_visible_size |})
  | Some target_order_id =>
      match ListBook.OrderMap.find target_order_id book.(tb_orders) with
      | None =>
         (book, {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |})
      | Some target_order =>
          let new_orders :=
            if is_full_remove then ListBook.OrderMap.remove target_order_id book.(tb_orders)
            else ListBook.OrderMap.add target_order_id {| id := target_order_id; size := (target_order.(size) - remove_qty)%Z; price := target_order.(price) |} book.(tb_orders)
          in
          match msg.(direction) with
          | Sell =>
              let '(new_asks, delta, start_pos) := tree_update_side target_order_id remove_qty is_full_remove target_order.(price) book.(tb_asks) in
              ({| tb_orders := new_orders; tb_bids := book.(tb_bids); tb_asks := new_asks |},
               {| delta_side := Sell; delta_price := target_order.(price); delta_val := delta; start_queue_position := start_pos |})
          | Buy =>
              let '(new_bids, delta, start_pos) := tree_update_side target_order_id remove_qty is_full_remove target_order.(price) book.(tb_bids) in
              ({| tb_orders := new_orders; tb_bids := new_bids; tb_asks := book.(tb_asks) |},
               {| delta_side := Buy; delta_price := target_order.(price); delta_val := delta; start_queue_position := start_pos |})
          end
      end
    end
  end.

(* The level an incoming order joins: the existing one, or a fresh one. *)
Definition tree_submit_level (old : option tree_level) (oid sz : Z) : tree_level :=
  match old with
  | Some l => {| tl_volume := (l.(tl_volume) + sz)%Z; tl_queue := SizeAugmentedQueue.enqueue oid sz l.(tl_queue) |}
  | None => {| tl_volume := sz; tl_queue := SizeAugmentedQueue.enqueue oid sz SizeAugmentedQueue.empty |}
  end.

Definition tree_process_initial_order (book : tree_book) (msg : message) : tree_book :=
  let final_orders := ListBook.OrderMap.add msg.(order_val).(id) msg.(order_val) book.(tb_orders) in
  match msg.(direction) with
  | Buy =>
      let level := tree_submit_level (ListBook.PriceMap.find msg.(order_val).(price) book.(tb_bids)) msg.(order_val).(id) msg.(order_val).(size) in
      {| tb_orders := final_orders; tb_bids := ListBook.PriceMap.add msg.(order_val).(price) level book.(tb_bids); tb_asks := book.(tb_asks) |}
  | Sell =>
      let level := tree_submit_level (ListBook.PriceMap.find msg.(order_val).(price) book.(tb_asks)) msg.(order_val).(id) msg.(order_val).(size) in
      {| tb_orders := final_orders; tb_bids := book.(tb_bids); tb_asks := ListBook.PriceMap.add msg.(order_val).(price) level book.(tb_asks) |}
  end.

Definition tree_process_message (book : tree_book) (msg : message) : (tree_book * queue_position_delta) :=
  let default_delta := {| delta_side := msg.(direction); delta_price := msg.(order_val).(price); delta_val := 0%Z; start_queue_position := 0%Z |} in
  match msg.(event_type_val) with
  | Submit => (tree_process_initial_order book msg, default_delta)
  | Cancel => tree_reduce_liquidity book msg
  | Delete => tree_reduce_liquidity book msg
  | ExecuteVisible => tree_reduce_liquidity book msg
  | ExecuteHidden => tree_reduce_liquidity book msg
  | _ => (book, default_delta)
  end.

Fixpoint tree_combine_levels (fuel : nat) (asks bids : list (Z * tree_level)) (acc : list Z) : list Z :=
  match fuel with
  | O => rev acc
  | S f =>
      match asks, bids with
      | nil, nil => rev acc
      | (ap, al) :: at_asks, (bp, bl) :: bt_bids =>
          tree_combine_levels f at_asks bt_bids (bl.(tl_volume) :: bp :: al.(tl_volume) :: ap :: acc)
      | (ap, al) :: at_asks, nil =>
          tree_combine_levels f at_asks nil (0%Z :: 0%Z :: al.(tl_volume) :: ap :: acc)
      | nil, (bp, bl) :: bt_bids =>
          tree_combine_levels f nil bt_bids (bl.(tl_volume) :: bp :: 0%Z :: 0%Z :: acc)
      end
  end.

Definition tree_get_top_n_levels (book : tree_book) (n : nat) : list Z :=
  let best_asks := ListBook.take_n n (ListBook.PriceMap.elements book.(tb_asks)) in
  let best_bids := ListBook.take_n n (rev (ListBook.PriceMap.elements book.(tb_bids))) in
  tree_combine_levels n best_asks best_bids nil.

(* ---------- Runtime check of the ValidMessage precondition ---------- *)

Definition tree_queue_has (q : SizeAugmentedQueue.t) (oid : Z) : bool :=
  match SizeAugmentedQueue.OrderMap.find oid q.(id_to_seq) with
  | Some _ => true
  | None => false
  end.

(* [oid] rests in the level at [level_price] of [same] and in no level of [opp]. *)
Definition tree_rests_on (same opp : ListBook.PriceMap.t tree_level) (level_price oid : Z) : bool :=
  match ListBook.PriceMap.find level_price same with
  | Some l => tree_queue_has l.(tl_queue) oid
  | None => false
  end &&
  forallb (fun kv => negb (tree_queue_has (snd kv).(tl_queue) oid)) (ListBook.PriceMap.elements opp).

Definition tree_check_active_message (book : tree_book) (msg : message) : bool :=
  Z.leb 0%Z msg.(order_val).(size) &&
  match msg.(event_type_val) with
  | ExecuteHidden => true
  | Submit =>
      match ListBook.OrderMap.find msg.(order_val).(id) book.(tb_orders) with
      | None => true
      | Some _ => false
      end
  | _ =>
      match tree_get_target_order_details book msg with
      | (Some oid, _, _) =>
          match ListBook.OrderMap.find oid book.(tb_orders) with
          | Some ord =>
              Z.leb 0%Z ord.(size) &&
              match msg.(direction) with
              | Sell => tree_rests_on book.(tb_asks) book.(tb_bids) ord.(price) oid
              | Buy => tree_rests_on book.(tb_bids) book.(tb_asks) ord.(price) oid
              end
          | None => false
          end
      | (None, _, _) => false
      end
  end.

(* Decides ValidMessage for the book the tree book represents
   (ValidMessageDecider.tree_check_valid_message_correct). It scans every level on
   the opposite side, so it is meant for audit runs, not for the hot path. *)
Definition tree_check_valid_message (book : tree_book) (msg : message) : bool :=
  match msg.(event_type_val) with
  | Unknown | CrossTrade | TradingHalt => true
  | _ => tree_check_active_message book msg
  end.

(* Fast decider that relies on UniqueSide to avoid scanning the opposite side. *)
Definition tree_check_cheap_active (book : tree_book) (msg : message) : bool :=
  Z.leb 0%Z msg.(order_val).(size) &&
  match msg.(event_type_val) with
  | ExecuteHidden => true
  | Submit =>
      match ListBook.OrderMap.find msg.(order_val).(id) book.(tb_orders) with
      | None => true
      | Some _ => false
      end
  | _ =>
      match tree_get_target_order_details book msg with
      | (Some oid, _, _) =>
          match ListBook.OrderMap.find oid book.(tb_orders) with
          | Some ord =>
              Z.leb 0%Z ord.(size) &&
              match msg.(direction) with
              | Sell =>
                  match ListBook.PriceMap.find ord.(price) book.(tb_asks) with
                  | Some l => tree_queue_has l.(tl_queue) oid
                  | None => false
                  end
              | Buy =>
                  match ListBook.PriceMap.find ord.(price) book.(tb_bids) with
                  | Some l => tree_queue_has l.(tl_queue) oid
                  | None => false
                  end
              end
          | None => false
          end
      | (None, _, _) => false
      end
  end.

Definition tree_check_cheap (book : tree_book) (msg : message) : bool :=
  match msg.(event_type_val) with
  | Unknown | CrossTrade | TradingHalt => true
  | _ => tree_check_cheap_active book msg
  end.

Definition tree_msg_side_map (book : tree_book) (msg : message) : ListBook.PriceMap.t tree_level :=
  match msg.(direction) with
  | Buy => book.(tb_bids)
  | Sell => book.(tb_asks)
  end.

Definition no_overflow_check (book : tree_book) (msg : message) : bool :=
  Z.ltb MachineInt.min_int msg.(order_val).(price) &&
  Z.leb msg.(order_val).(price) MachineInt.max_int &&
  match msg.(event_type_val) with
  | Submit =>
      Z.leb msg.(order_val).(size) MachineInt.max_int &&
      match ListBook.PriceMap.find msg.(order_val).(price) (tree_msg_side_map book msg) with
      | Some l => MachineInt.add_fits l.(tl_volume) msg.(order_val).(size) &&
                  Z.ltb (SizeAugmentedQueue.next_seq l.(tl_queue)) MachineInt.max_int
      | None => true
      end
  | _ => true
  end.

