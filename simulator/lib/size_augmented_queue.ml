type tree =
  | Leaf
  | Node of int * int * int * int * int * tree * tree
  (* height, key (seq), order_id, size, sum_size, left, right *)

module IntMap = Map.Make(Int)

type t = {
  tree : tree;
  id_to_seq : int IntMap.t;
  next_seq : int;
}

let empty = {
  tree = Leaf;
  id_to_seq = IntMap.empty;
  next_seq = 0;
}

let is_empty q =
  match q.tree with
  | Leaf -> true
  | _ -> false


let height = function
  | Leaf -> 0
  | Node (h, _, _, _, _, _, _) -> h

let size = function
  | Leaf -> 0
  | Node (_, _, _, _, sum_size, _, _) -> sum_size

let make_node key order_id sz left right =
  let h = 1 + max (height left) (height right) in
  let sum_size = sz + size left + size right in
  Node (h, key, order_id, sz, sum_size, left, right)

let balance key order_id sz left right =
  let hl = height left in
  let hr = height right in
  if hl > hr + 2 then
    match left with
    | Node (_, lk, loid, lsz, _, ll, lr) ->
        if height ll >= height lr then
          make_node lk loid lsz ll (make_node key order_id sz lr right)
        else
          (match lr with
          | Node (_, lrk, lroid, lrsz, _, lrl, lrr) ->
              make_node lrk lroid lrsz (make_node lk loid lsz ll lrl) (make_node key order_id sz lrr right)
          | Leaf -> assert false)
    | Leaf -> assert false
  else if hr > hl + 2 then
    match right with
    | Node (_, rk, roid, rsz, _, rl, rr) ->
        if height rr >= height rl then
          make_node rk roid rsz (make_node key order_id sz left rl) rr
        else
          (match rl with
          | Node (_, rlk, rloid, rlsz, _, rll, rlr) ->
              make_node rlk rloid rlsz (make_node key order_id sz left rll) (make_node rk roid rsz rlr rr)
          | Leaf -> assert false)
    | Leaf -> assert false
  else
    make_node key order_id sz left right

let rec insert_tree tree key order_id sz =
  match tree with
  | Leaf -> make_node key order_id sz Leaf Leaf
  | Node (_, k, oid, s, _, left, right) ->
      if key < k then
        balance k oid s (insert_tree left key order_id sz) right
      else if key > k then
        balance k oid s left (insert_tree right key order_id sz)
      else
        make_node k oid sz left right

let rec min_node = function
  | Leaf -> assert false
  | Node (_, k, oid, s, _, Leaf, _) -> (k, oid, s)
  | Node (_, _, _, _, _, left, _) -> min_node left

let rec remove_min = function
  | Leaf -> assert false
  | Node (_, _, _, _, _, Leaf, right) -> right
  | Node (_, k, oid, s, _, left, right) ->
      balance k oid s (remove_min left) right

let rec delete_tree tree key =
  match tree with
  | Leaf -> Leaf
  | Node (_, k, oid, s, _, left, right) ->
      if key < k then
        balance k oid s (delete_tree left key) right
      else if key > k then
        balance k oid s left (delete_tree right key)
      else
        match left, right with
        | Leaf, r -> r
        | l, Leaf -> l
        | l, r ->
            let (min_k, min_oid, min_s) = min_node r in
            balance min_k min_oid min_s l (remove_min r)

let enqueue oid sz q =
  let seq = q.next_seq in
  let new_tree = insert_tree q.tree seq oid sz in
  let new_id_to_seq = IntMap.add oid seq q.id_to_seq in
  {
    tree = new_tree;
    id_to_seq = new_id_to_seq;
    next_seq = seq + 1;
  }

let rec get_position_tree tree key =
  match tree with
  | Leaf -> 0
  | Node (_, k, _, s, _, left, right) ->
      if key < k then
        get_position_tree left key
      else if key > k then
        s + size left + get_position_tree right key
      else
        size left

let get_position oid q =
  match IntMap.find_opt oid q.id_to_seq with
  | None -> 0
  | Some seq -> get_position_tree q.tree seq

let cancel oid remove_qty is_full_remove q =
  match IntMap.find_opt oid q.id_to_seq with
  | None -> (q, 0, 0)
  | Some seq ->
      let start_pos = get_position_tree q.tree seq in
      let delta = -remove_qty in
      if is_full_remove then
        let new_tree = delete_tree q.tree seq in
        let new_id_to_seq = IntMap.remove oid q.id_to_seq in
        ({ q with tree = new_tree; id_to_seq = new_id_to_seq }, delta, start_pos)
      else
        (* For a partial cancel, we don't delete the node, we just update its size *)
        let rec update_size = function
          | Leaf -> Leaf
          | Node (_, k, oid_node, s, _, left, right) ->
              if seq < k then
                balance k oid_node s (update_size left) right
              else if seq > k then
                balance k oid_node s left (update_size right)
              else
                make_node k oid_node (s - remove_qty) left right
        in
        let new_tree = update_size q.tree in
        ({ q with tree = new_tree }, delta, start_pos)

let queue_rev_list q =
  let rec go acc pos = function
    | Leaf -> (acc, pos)
    | Node (_, _, oid, s, _, left, right) ->
        let (left_acc, mid_pos) = go acc pos left in
        let current_pos = mid_pos in
        let next_pos = mid_pos + s in
        go ((oid, current_pos) :: left_acc) next_pos right
  in
  let (lst, _) = go [] 0 q.tree in
  lst
