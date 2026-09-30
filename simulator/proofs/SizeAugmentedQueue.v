From Coq Require Import ZArith.
From Coq Require Import List.
Require Import proofs.Models.

From Coq Require Import FSets.FMapAVL.
From Coq Require Import Structures.OrderedTypeEx.

Module OrderMap := FMapAVL.Make Z_as_OT.

Import ListNotations.

Inductive tree : Type :=
  | Leaf
  | Node (h key oid sz sum_sz : Z) (l r : tree).

Definition seq_map : Type := OrderMap.t Z.

Record queue_t : Type := {
  q_tree : tree;
  id_to_seq : seq_map;
  next_seq : Z
}.

Definition t := queue_t.

Definition empty : t := {|
  q_tree := Leaf;
  id_to_seq := OrderMap.empty Z;
  next_seq := 0%Z
|}.

Definition is_empty (q : t) : bool :=
  match q.(q_tree) with
  | Leaf => true
  | _ => false
  end.

Definition height (tr : tree) : Z :=
  match tr with
  | Leaf => 0%Z
  | Node h _ _ _ _ _ _ => h
  end.

Definition tree_size (tr : tree) : Z :=
  match tr with
  | Leaf => 0%Z
  | Node _ _ _ _ sum_sz _ _ => sum_sz
  end.

Definition make_node (key oid sz : Z) (l r : tree) : tree :=
  let h := (1 + Z.max (height l) (height r))%Z in
  let sum_sz := (sz + tree_size l + tree_size r)%Z in
  Node h key oid sz sum_sz l r.

Definition balance (key oid sz : Z) (l r : tree) : tree :=
  let hl := height l in
  let hr := height r in
  if Z.gtb hl (hr + 2) then
    match l with
    | Node _ lk loid lsz _ ll lr =>
        if Z.geb (height ll) (height lr) then
          make_node lk loid lsz ll (make_node key oid sz lr r)
        else
          match lr with
          | Node _ lrk lroid lrsz _ lrl lrr =>
              make_node lrk lroid lrsz (make_node lk loid lsz ll lrl) (make_node key oid sz lrr r)
          | Leaf => make_node key oid sz l r
          end
    | Leaf => make_node key oid sz l r
    end
  else if Z.gtb hr (hl + 2) then
    match r with
    | Node _ rk roid rsz _ rl rr =>
        if Z.geb (height rr) (height rl) then
          make_node rk roid rsz (make_node key oid sz l rl) rr
        else
          match rl with
          | Node _ rlk rloid rlsz _ rll rlr =>
              make_node rlk rloid rlsz (make_node key oid sz l rll) (make_node rk roid rsz rlr rr)
          | Leaf => make_node key oid sz l r
          end
    | Leaf => make_node key oid sz l r
    end
  else
    make_node key oid sz l r.

Fixpoint insert_tree (tr : tree) (key oid sz : Z) : tree :=
  match tr with
  | Leaf => make_node key oid sz Leaf Leaf
  | Node _ k o s _ l r =>
      if Z.ltb key k then
        balance k o s (insert_tree l key oid sz) r
      else if Z.gtb key k then
        balance k o s l (insert_tree r key oid sz)
      else
        make_node k o sz l r
  end.

Fixpoint min_node (tr : tree) : Z * Z * Z :=
  match tr with
  | Leaf => (0%Z, 0%Z, 0%Z)
  | Node _ k o s _ Leaf _ => (k, o, s)
  | Node _ _ _ _ _ l _ => min_node l
  end.

Fixpoint remove_min (tr : tree) : tree :=
  match tr with
  | Leaf => Leaf
  | Node _ _ _ _ _ Leaf r => r
  | Node _ k o s _ l r =>
      balance k o s (remove_min l) r
  end.

Fixpoint delete_tree (tr : tree) (key : Z) : tree :=
  match tr with
  | Leaf => Leaf
  | Node _ k o s _ l r =>
      if Z.ltb key k then
        balance k o s (delete_tree l key) r
      else if Z.gtb key k then
        balance k o s l (delete_tree r key)
      else
        match l, r with
        | Leaf, r_node => r_node
        | l_node, Leaf => l_node
        | l_node, r_node =>
            let '(min_k, min_oid, min_s) := min_node r_node in
            balance min_k min_oid min_s l_node (remove_min r_node)
        end
  end.

Definition enqueue (oid sz : Z) (q : t) : t :=
  let seq := q.(next_seq) in
  let new_tree := insert_tree q.(q_tree) seq oid sz in
  let new_id_to_seq := OrderMap.add oid seq q.(id_to_seq) in
  {|
    q_tree := new_tree;
    id_to_seq := new_id_to_seq;
    next_seq := (seq + 1)%Z
  |}.

Fixpoint get_position_tree (tr : tree) (key : Z) : Z :=
  match tr with
  | Leaf => 0%Z
  | Node _ k _ s _ l r =>
      if Z.ltb key k then
        get_position_tree l key
      else if Z.gtb key k then
        (s + tree_size l + get_position_tree r key)%Z
      else
        tree_size l
  end.

Definition get_position (oid : Z) (q : t) : Z :=
  match OrderMap.find oid q.(id_to_seq) with
  | None => 0%Z
  | Some seq => get_position_tree q.(q_tree) seq
  end.

Fixpoint update_size_tree (tr : tree) (seq remove_qty : Z) : tree :=
  match tr with
  | Leaf => Leaf
  | Node _ k oid_node s _ l r =>
      if Z.ltb seq k then
        balance k oid_node s (update_size_tree l seq remove_qty) r
      else if Z.gtb seq k then
        balance k oid_node s l (update_size_tree r seq remove_qty)
      else
        make_node k oid_node (s - remove_qty)%Z l r
  end.

Definition cancel (oid remove_qty : Z) (is_full_remove : bool) (q : t) : t * Z * Z :=
  match OrderMap.find oid q.(id_to_seq) with
  | None => (q, 0%Z, 0%Z)
  | Some seq =>
      let start_pos := get_position_tree q.(q_tree) seq in
      let delta := Z.opp remove_qty in
      if is_full_remove then
        let new_tree := delete_tree q.(q_tree) seq in
        let new_id_to_seq := OrderMap.remove oid q.(id_to_seq) in
        ({| q_tree := new_tree; id_to_seq := new_id_to_seq; next_seq := q.(next_seq) |}, delta, start_pos)
      else
        let new_tree := update_size_tree q.(q_tree) seq remove_qty in
        ({| q_tree := new_tree; id_to_seq := q.(id_to_seq); next_seq := q.(next_seq) |}, delta, start_pos)
  end.

Fixpoint queue_rev_list_go (acc : list (Z * Z)) (pos : Z) (tr : tree) : list (Z * Z) * Z :=
  match tr with
  | Leaf => (acc, pos)
  | Node _ _ oid s _ l r =>
      let '(left_acc, mid_pos) := queue_rev_list_go acc pos l in
      let current_pos := mid_pos in
      let next_pos := (mid_pos + s)%Z in
      queue_rev_list_go ((oid, current_pos) :: left_acc) next_pos r
  end.

Definition queue_rev_list (q : t) : list (Z * Z) :=
  fst (queue_rev_list_go [] 0%Z q.(q_tree)).
