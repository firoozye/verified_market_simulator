open Models

module OrderMap = Models.OrderMap
module PriceMap = Models.PriceMap

(* ========================================================================= *)
(* Baseline 5a: Native functional list queue with full O(n) position shifting *)
(* ========================================================================= *)
module Baseline_5a_list = struct
  type price_level = {
    total_volume : int;
    queue_rev : (int * int) list; (* (oid, queue_pos) in reverse arrival order *)
  }
  type book = {
    orders : order OrderMap.t;
    bids : price_level PriceMap.t;
    asks : price_level PriceMap.t;
  }
  let empty : book = {
    orders = OrderMap.empty;
    bids = PriceMap.empty;
    asks = PriceMap.empty;
  }

  let get_target_order_details book (msg : message) =
    match OrderMap.find_opt msg.order.id book.orders with
    | Some target_order ->
        let is_full = msg.event_type = Delete || msg.order.size >= target_order.size in
        (Some msg.order.id, min msg.order.size target_order.size, is_full)
    | None ->
        let anon_id = -msg.order.price in
        match OrderMap.find_opt anon_id book.orders with
        | Some target_order ->
            let is_full = target_order.size <= msg.order.size in
            (Some anon_id, min msg.order.size target_order.size, is_full)
        | None -> (None, 0, false)

  let apply_queue_reduction oid remove_qty old_level is_full_remove =
    let queue = List.rev old_level.queue_rev in
    let rec filter_and_shift acc delta start_pos = function
      | [] -> (acc, delta, start_pos)
      | (q_oid, q_pos) :: rest ->
          if q_oid = oid then
            let next_delta = -remove_qty in
            let next_acc = if is_full_remove then acc else (q_oid, q_pos) :: acc in
            filter_and_shift next_acc next_delta q_pos rest
          else
            filter_and_shift ((q_oid, q_pos + delta) :: acc) delta start_pos rest
    in
    let (new_queue_rev, delta, start_pos) = filter_and_shift [] 0 0 queue in
    let new_total_volume = old_level.total_volume - remove_qty in
    ({ total_volume = new_total_volume; queue_rev = new_queue_rev }, delta, start_pos)

  let reduce_liquidity book (msg : message) =
    let (target_order_id_opt, remove_qty, is_full_remove) =
      if msg.event_type = ExecuteHidden then (None, 0, false)
      else get_target_order_details book msg
    in
    match target_order_id_opt with
    | None ->
        let target_map = match msg.direction with Sell -> book.asks | Buy -> book.bids in
        let new_map = match PriceMap.find_opt msg.order.price target_map with
          | Some l when l.total_volume > 0 ->
              let final_size = max 0 (l.total_volume - msg.order.size) in
              if final_size > 0 || l.queue_rev <> [] then
                PriceMap.add msg.order.price { l with total_volume = final_size } target_map
              else
                PriceMap.remove msg.order.price target_map
          | _ -> target_map
        in
        let new_book = match msg.direction with
          | Sell -> { book with asks = new_map }
          | Buy -> { book with bids = new_map }
        in
        (new_book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
    | Some target_order_id ->
        match OrderMap.find_opt target_order_id book.orders with
        | None ->
            (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
        | Some target_order ->
            let new_orders =
              if is_full_remove then OrderMap.remove target_order_id book.orders
              else OrderMap.add target_order_id { target_order with size = target_order.size - remove_qty } book.orders
            in
            let update_side map =
              match PriceMap.find_opt target_order.price map with
              | None -> (map, 0, 0)
              | Some old_level ->
                  let new_level, delta, start_pos = apply_queue_reduction target_order_id remove_qty old_level is_full_remove in
                  let new_map =
                    if new_level.total_volume > 0 || new_level.queue_rev <> [] then
                      PriceMap.add target_order.price new_level map
                    else
                      PriceMap.remove target_order.price map
                  in
                  (new_map, delta, start_pos)
            in
            match msg.direction with
            | Sell ->
                let new_asks, delta, start_pos = update_side book.asks in
                ({ orders = new_orders; bids = book.bids; asks = new_asks },
                 { side = Sell; price = target_order.price; delta; start_queue_position = start_pos })
            | Buy ->
                let new_bids, delta, start_pos = update_side book.bids in
                ({ orders = new_orders; bids = new_bids; asks = book.asks },
                 { side = Buy; price = target_order.price; delta; start_queue_position = start_pos })

  let process_initial_order book (msg : message) =
    let is_buy = match msg.direction with Buy -> true | Sell -> false in
    let final_orders = OrderMap.add msg.order.id msg.order book.orders in
    if is_buy then
      let new_bids =
        let level =
          match PriceMap.find_opt msg.order.price book.bids with
          | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
          | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0)] }
        in
        PriceMap.add msg.order.price level book.bids
      in
      { orders = final_orders; bids = new_bids; asks = book.asks }
    else
      let new_asks =
        let level =
          match PriceMap.find_opt msg.order.price book.asks with
          | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, l.total_volume) :: l.queue_rev }
          | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, 0)] }
        in
        PriceMap.add msg.order.price level book.asks
      in
      { orders = final_orders; bids = book.bids; asks = new_asks }

  let process_message book (msg : message) =
    match msg.event_type with
    | Submit ->
        let b = process_initial_order book msg in
        (b, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
    | Cancel | Delete | ExecuteVisible ->
        reduce_liquidity book msg
    | ExecuteHidden | CrossTrade | TradingHalt | _ ->
        (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })

  let dump_positions (book : book) =
    let dump_side map =
      PriceMap.bindings map |> List.map (fun (p, lvl) -> (p, lvl.total_volume, List.rev lvl.queue_rev))
    in
    (OrderMap.cardinal book.orders, dump_side book.bids, dump_side book.asks)
end

(* ========================================================================= *)
(* Baseline 5b: Fast on-demand prefix volume calculation (stores only sizes)  *)
(* ========================================================================= *)
module Baseline_5b_ondemand = struct
  type price_level = {
    total_volume : int;
    queue_rev : (int * int) list; (* (oid, size) in reverse arrival order *)
  }
  type book = {
    orders : order OrderMap.t;
    bids : price_level PriceMap.t;
    asks : price_level PriceMap.t;
  }
  let empty : book = {
    orders = OrderMap.empty;
    bids = PriceMap.empty;
    asks = PriceMap.empty;
  }

  let get_target_order_details book (msg : message) =
    match OrderMap.find_opt msg.order.id book.orders with
    | Some target_order ->
        let is_full = msg.event_type = Delete || msg.order.size >= target_order.size in
        (Some msg.order.id, min msg.order.size target_order.size, is_full)
    | None ->
        let anon_id = -msg.order.price in
        match OrderMap.find_opt anon_id book.orders with
        | Some target_order ->
            let is_full = target_order.size <= msg.order.size in
            (Some anon_id, min msg.order.size target_order.size, is_full)
        | None -> (None, 0, false)

  let apply_queue_reduction oid remove_qty old_level is_full_remove =
    let queue = List.rev old_level.queue_rev in
    let rec go acc_rev sum_pos = function
      | [] -> (old_level.queue_rev, 0, 0)
      | (q_oid, sz) :: rest ->
          if q_oid = oid then
            let start_pos = sum_pos in
            let delta = -remove_qty in
            let new_queue_rev =
              if is_full_remove then
                List.rev_append rest acc_rev
              else
                List.rev_append rest ((q_oid, sz - remove_qty) :: acc_rev)
            in
            (new_queue_rev, delta, start_pos)
          else
            go ((q_oid, sz) :: acc_rev) (sum_pos + sz) rest
    in
    let (new_queue_rev, delta, start_pos) = go [] 0 queue in
    let new_total_volume = old_level.total_volume - remove_qty in
    ({ total_volume = new_total_volume; queue_rev = new_queue_rev }, delta, start_pos)

  let reduce_liquidity book (msg : message) =
    let (target_order_id_opt, remove_qty, is_full_remove) =
      if msg.event_type = ExecuteHidden then (None, 0, false)
      else get_target_order_details book msg
    in
    match target_order_id_opt with
    | None ->
        let target_map = match msg.direction with Sell -> book.asks | Buy -> book.bids in
        let new_map = match PriceMap.find_opt msg.order.price target_map with
          | Some l when l.total_volume > 0 ->
              let final_size = max 0 (l.total_volume - msg.order.size) in
              if final_size > 0 || l.queue_rev <> [] then
                PriceMap.add msg.order.price { l with total_volume = final_size } target_map
              else
                PriceMap.remove msg.order.price target_map
          | _ -> target_map
        in
        let new_book = match msg.direction with
          | Sell -> { book with asks = new_map }
          | Buy -> { book with bids = new_map }
        in
        (new_book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
    | Some target_order_id ->
        match OrderMap.find_opt target_order_id book.orders with
        | None ->
            (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
        | Some target_order ->
            let new_orders =
              if is_full_remove then OrderMap.remove target_order_id book.orders
              else OrderMap.add target_order_id { target_order with size = target_order.size - remove_qty } book.orders
            in
            let update_side map =
              match PriceMap.find_opt target_order.price map with
              | None -> (map, 0, 0)
              | Some old_level ->
                  let new_level, delta, start_pos = apply_queue_reduction target_order_id remove_qty old_level is_full_remove in
                  let new_map =
                    if new_level.total_volume > 0 || new_level.queue_rev <> [] then
                      PriceMap.add target_order.price new_level map
                    else
                      PriceMap.remove target_order.price map
                  in
                  (new_map, delta, start_pos)
            in
            match msg.direction with
            | Sell ->
                let new_asks, delta, start_pos = update_side book.asks in
                ({ orders = new_orders; bids = book.bids; asks = new_asks },
                 { side = Sell; price = target_order.price; delta; start_queue_position = start_pos })
            | Buy ->
                let new_bids, delta, start_pos = update_side book.bids in
                ({ orders = new_orders; bids = new_bids; asks = book.asks },
                 { side = Buy; price = target_order.price; delta; start_queue_position = start_pos })

  let process_initial_order book (msg : message) =
    let is_buy = match msg.direction with Buy -> true | Sell -> false in
    let final_orders = OrderMap.add msg.order.id msg.order book.orders in
    if is_buy then
      let new_bids =
        let level =
          match PriceMap.find_opt msg.order.price book.bids with
          | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, msg.order.size) :: l.queue_rev }
          | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, msg.order.size)] }
        in
        PriceMap.add msg.order.price level book.bids
      in
      { orders = final_orders; bids = new_bids; asks = book.asks }
    else
      let new_asks =
        let level =
          match PriceMap.find_opt msg.order.price book.asks with
          | Some l -> { total_volume = l.total_volume + msg.order.size; queue_rev = (msg.order.id, msg.order.size) :: l.queue_rev }
          | None -> { total_volume = msg.order.size; queue_rev = [(msg.order.id, msg.order.size)] }
        in
        PriceMap.add msg.order.price level book.asks
      in
      { orders = final_orders; bids = book.bids; asks = new_asks }

  let process_message book (msg : message) =
    match msg.event_type with
    | Submit ->
        let b = process_initial_order book msg in
        (b, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
    | Cancel | Delete | ExecuteVisible ->
        reduce_liquidity book msg
    | ExecuteHidden | CrossTrade | TradingHalt | _ ->
        (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })

  let dump_positions (book : book) =
    let dump_side map =
      PriceMap.bindings map |> List.map (fun (p, lvl) ->
        let rec compute_positions acc_pos = function
          | [] -> []
          | (oid, sz) :: rest -> (oid, acc_pos) :: compute_positions (acc_pos + sz) rest
        in
        let positions = compute_positions 0 (List.rev lvl.queue_rev) in
        (p, lvl.total_volume, positions)
      )
    in
    (OrderMap.cardinal book.orders, dump_side book.bids, dump_side book.asks)
end

(* ========================================================================= *)
(* Baseline 5c: Hand-written size-augmented AVL tree queue                   *)
(* Mirrors verified TreeBook / SizeAugmentedQueue architecture in pure OCaml *)
(* ========================================================================= *)
module Baseline_5c_tree = struct
  type tree =
    | Leaf
    | Node of int * int * int * int * int * tree * tree
    (* height, seq, oid, sz, sum_sz, left, right *)

  type queue_t = {
    q_tree : tree;
    id_to_seq : int OrderMap.t;
    next_seq : int;
  }

  let empty_queue = {
    q_tree = Leaf;
    id_to_seq = OrderMap.empty;
    next_seq = 0;
  }

  let is_empty_queue q =
    match q.q_tree with
    | Leaf -> true
    | _ -> false

  let height = function
    | Leaf -> 0
    | Node (h, _, _, _, _, _, _) -> h

  let tree_size = function
    | Leaf -> 0
    | Node (_, _, _, _, sum_sz, _, _) -> sum_sz

  let make_node key oid sz l r =
    let h = 1 + max (height l) (height r) in
    let sum_sz = sz + tree_size l + tree_size r in
    Node (h, key, oid, sz, sum_sz, l, r)

  let balance key oid sz l r =
    let hl = height l in
    let hr = height r in
    if hl > hr + 2 then
      match l with
      | Node (_, lk, loid, lsz, _, ll, lr) ->
          if height ll >= height lr then
            make_node lk loid lsz ll (make_node key oid sz lr r)
          else
            (match lr with
            | Node (_, lrk, lroid, lrsz, _, lrl, lrr) ->
                make_node lrk lroid lrsz (make_node lk loid lsz ll lrl) (make_node key oid sz lrr r)
            | Leaf -> make_node key oid sz l r)
      | Leaf -> make_node key oid sz l r
    else if hr > hl + 2 then
      match r with
      | Node (_, rk, roid, rsz, _, rl, rr) ->
          if height rr >= height rl then
            make_node rk roid rsz (make_node key oid sz l rl) rr
          else
            (match rl with
            | Node (_, rlk, rloid, rlsz, _, rll, rlr) ->
                make_node rlk rloid rlsz (make_node key oid sz l rll) (make_node rk roid rsz rlr rr)
            | Leaf -> make_node key oid sz l r)
      | Leaf -> make_node key oid sz l r
    else
      make_node key oid sz l r

  let rec insert_tree tr key oid sz =
    match tr with
    | Leaf -> make_node key oid sz Leaf Leaf
    | Node (_, k, o, s, _, l, r) ->
        if key < k then
          balance k o s (insert_tree l key oid sz) r
        else if key > k then
          balance k o s l (insert_tree r key oid sz)
        else
          make_node k o sz l r

  let rec min_node = function
    | Leaf -> (0, 0, 0)
    | Node (_, k, o, s, _, Leaf, _) -> (k, o, s)
    | Node (_, _, _, _, _, l, _) -> min_node l

  let rec remove_min = function
    | Leaf -> Leaf
    | Node (_, _, _, _, _, Leaf, r) -> r
    | Node (_, k, o, s, _, l, r) ->
        balance k o s (remove_min l) r

  let rec delete_tree tr key =
    match tr with
    | Leaf -> Leaf
    | Node (_, k, o, s, _, l, r) ->
        if key < k then
          balance k o s (delete_tree l key) r
        else if key > k then
          balance k o s l (delete_tree r key)
        else
          match l, r with
          | Leaf, r_node -> r_node
          | l_node, Leaf -> l_node
          | l_node, r_node ->
              let (min_k, min_oid, min_s) = min_node r_node in
              balance min_k min_oid min_s l_node (remove_min r_node)

  let enqueue oid sz q =
    let seq = q.next_seq in
    let new_tree = insert_tree q.q_tree seq oid sz in
    let new_id_to_seq = OrderMap.add oid seq q.id_to_seq in
    { q_tree = new_tree; id_to_seq = new_id_to_seq; next_seq = seq + 1 }

  let rec get_position_tree tr key =
    match tr with
    | Leaf -> 0
    | Node (_, k, _, s, _, l, r) ->
        if key < k then
          get_position_tree l key
        else if key > k then
          s + tree_size l + get_position_tree r key
        else
          tree_size l

  let get_position oid q =
    match OrderMap.find_opt oid q.id_to_seq with
    | None -> 0
    | Some seq -> get_position_tree q.q_tree seq

  let rec update_size_tree tr seq remove_qty =
    match tr with
    | Leaf -> Leaf
    | Node (_, k, oid_node, s, _, l, r) ->
        if seq < k then
          balance k oid_node s (update_size_tree l seq remove_qty) r
        else if seq > k then
          balance k oid_node s l (update_size_tree r seq remove_qty)
        else
          make_node k oid_node (s - remove_qty) l r

  let cancel oid remove_qty is_full_remove q =
    match OrderMap.find_opt oid q.id_to_seq with
    | None -> (q, 0, 0)
    | Some seq ->
        let start_pos = get_position_tree q.q_tree seq in
        let delta = -remove_qty in
        if is_full_remove then
          let new_tree = delete_tree q.q_tree seq in
          let new_id_to_seq = OrderMap.remove oid q.id_to_seq in
          ({ q_tree = new_tree; id_to_seq = new_id_to_seq; next_seq = q.next_seq }, delta, start_pos)
        else
          let new_tree = update_size_tree q.q_tree seq remove_qty in
          ({ q with q_tree = new_tree }, delta, start_pos)

  let rec queue_rev_list_go acc pos tr =
    match tr with
    | Leaf -> (acc, pos)
    | Node (_, _, oid, s, _, l, r) ->
        let (left_acc, mid_pos) = queue_rev_list_go acc pos l in
        let current_pos = mid_pos in
        let next_pos = mid_pos + s in
        queue_rev_list_go ((oid, current_pos) :: left_acc) next_pos r

  let queue_rev_list q =
    fst (queue_rev_list_go [] 0 q.q_tree)

  type price_level = {
    total_volume : int;
    queue : queue_t;
  }

  type book = {
    orders : order OrderMap.t;
    bids : price_level PriceMap.t;
    asks : price_level PriceMap.t;
  }

  let empty : book = {
    orders = OrderMap.empty;
    bids = PriceMap.empty;
    asks = PriceMap.empty;
  }

  let get_target_order_details book (msg : message) =
    match OrderMap.find_opt msg.order.id book.orders with
    | Some target_order ->
        let is_full = msg.event_type = Delete || target_order.size <= msg.order.size in
        let qty = if is_full then target_order.size else msg.order.size in
        (Some msg.order.id, qty, is_full)
    | None ->
        let anon_id = -msg.order.price in
        match OrderMap.find_opt anon_id book.orders with
        | Some target_order ->
            let is_full = target_order.size <= msg.order.size in
            let qty = if is_full then target_order.size else msg.order.size in
            (Some anon_id, qty, is_full)
        | None -> (None, msg.order.size, false)

  let apply_queue_reduction oid remove_qty old_level is_full_remove =
    let (new_queue, delta, start_pos) = cancel oid remove_qty is_full_remove old_level.queue in
    let new_total_volume = old_level.total_volume - remove_qty in
    ({ total_volume = new_total_volume; queue = new_queue }, delta, start_pos)

  let update_side oid remove_qty is_full_remove level_price map =
    match PriceMap.find_opt level_price map with
    | None -> (map, 0, 0)
    | Some old_level ->
        let (new_level, delta, start_pos) = apply_queue_reduction oid remove_qty old_level is_full_remove in
        let new_map =
          if new_level.total_volume > 0 || not (is_empty_queue new_level.queue) then
            PriceMap.add level_price new_level map
          else
            PriceMap.remove level_price map
        in
        (new_map, delta, start_pos)

  let reduce_liquidity book (msg : message) =
    match msg.event_type with
    | ExecuteHidden ->
        (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
    | _ ->
        let (target_order_id_opt, remove_qty, is_full_remove) = get_target_order_details book msg in
        match target_order_id_opt with
        | None ->
            let target_map = match msg.direction with Sell -> book.asks | Buy -> book.bids in
            let visible_level_opt = PriceMap.find_opt msg.order.price target_map in
            let total_visible_size = match visible_level_opt with Some l -> l.total_volume | None -> 0 in
            if total_visible_size > 0 then
              match visible_level_opt with
              | None ->
                  (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = total_visible_size })
              | Some level ->
                  let new_volume = max 0 (level.total_volume - remove_qty) in
                  let new_map =
                    if new_volume = 0 && is_empty_queue level.queue then
                      PriceMap.remove msg.order.price target_map
                    else
                      PriceMap.add msg.order.price { level with total_volume = new_volume } target_map
                  in
                  let new_book = match msg.direction with
                    | Sell -> { book with asks = new_map }
                    | Buy -> { book with bids = new_map }
                  in
                  (new_book, { side = msg.direction; price = msg.order.price; delta = -remove_qty; start_queue_position = 0 })
            else
              (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = total_visible_size })
        | Some target_order_id ->
            match OrderMap.find_opt target_order_id book.orders with
            | None ->
                (book, { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 })
            | Some target_order ->
                let new_orders =
                  if is_full_remove then OrderMap.remove target_order_id book.orders
                  else OrderMap.add target_order_id { target_order with size = target_order.size - remove_qty } book.orders
                in
                match msg.direction with
                | Sell ->
                    let (new_asks, delta, start_pos) = update_side target_order_id remove_qty is_full_remove target_order.price book.asks in
                    ({ orders = new_orders; bids = book.bids; asks = new_asks },
                     { side = Sell; price = target_order.price; delta; start_queue_position = start_pos })
                | Buy ->
                    let (new_bids, delta, start_pos) = update_side target_order_id remove_qty is_full_remove target_order.price book.bids in
                    ({ orders = new_orders; bids = new_bids; asks = book.asks },
                     { side = Buy; price = target_order.price; delta; start_queue_position = start_pos })

  let submit_level old oid sz =
    match old with
    | Some l -> { total_volume = l.total_volume + sz; queue = enqueue oid sz l.queue }
    | None -> { total_volume = sz; queue = enqueue oid sz empty_queue }

  let process_initial_order book (msg : message) =
    let final_orders = OrderMap.add msg.order.id msg.order book.orders in
    match msg.direction with
    | Buy ->
        let level = submit_level (PriceMap.find_opt msg.order.price book.bids) msg.order.id msg.order.size in
        { orders = final_orders; bids = PriceMap.add msg.order.price level book.bids; asks = book.asks }
    | Sell ->
        let level = submit_level (PriceMap.find_opt msg.order.price book.asks) msg.order.id msg.order.size in
        { orders = final_orders; bids = book.bids; asks = PriceMap.add msg.order.price level book.asks }

  let process_message book (msg : message) =
    let default_delta = { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 } in
    match msg.event_type with
    | Submit ->
        (process_initial_order book msg, default_delta)
    | Cancel | Delete | ExecuteVisible | ExecuteHidden ->
        reduce_liquidity book msg
    | _ ->
        (book, default_delta)

  let dump_positions (book : book) =
    let dump_side map =
      PriceMap.bindings map |> List.map (fun (p, lvl) ->
        (p, lvl.total_volume, List.rev (queue_rev_list lvl.queue))
      )
    in
    (OrderMap.cardinal book.orders, dump_side book.bids, dump_side book.asks)
end
