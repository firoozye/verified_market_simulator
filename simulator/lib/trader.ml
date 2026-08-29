open Models

module Make (Book : Order_book.S) = struct
  type strategy_id = int

  module IntMap = Map.Make(Int)

  type state = {
    positions : int IntMap.t;
    desired_bids : int IntMap.t IntMap.t;
    desired_asks : int IntMap.t IntMap.t;
    active_orders : (int * side * int * int) list;
    next_order_id : int;
  }

  let default_state = {
    positions = IntMap.empty;
    desired_bids = IntMap.empty;
    desired_asks = IntMap.empty;
    active_orders = [];
    next_order_id = 1;
  }

  let map_of_list list =
    List.fold_left (fun acc (p, sz) -> IntMap.add p sz acc) IntMap.empty list

  let update_strategy_quotes state strat_id ~position ~desired_bids ~desired_asks =
    let next_positions = IntMap.add strat_id position state.positions in
    let next_desired_bids = IntMap.add strat_id (map_of_list desired_bids) state.desired_bids in
    let next_desired_asks = IntMap.add strat_id (map_of_list desired_asks) state.desired_asks in

    let collect_prices map_of_maps =
      IntMap.fold (fun _ price_map acc ->
        IntMap.fold (fun p _ acc_set -> IntMap.add p () acc_set) price_map acc
      ) map_of_maps IntMap.empty
    in

    let bid_prices = collect_prices next_desired_bids in
    let ask_prices = collect_prices next_desired_asks in

    let get_sum_vol map_of_maps price =
      IntMap.fold (fun _ price_map sum ->
        match IntMap.find_opt price price_map with
        | Some sz -> sum + sz
        | None -> sum
      ) map_of_maps 0
    in

    let net_bids =
      IntMap.fold (fun price _ acc ->
        let bid_sz = get_sum_vol next_desired_bids price in
        let ask_sz = get_sum_vol next_desired_asks price in
        if bid_sz > ask_sz then (price, bid_sz - ask_sz) :: acc else acc
      ) bid_prices []
    in

    let net_asks =
      IntMap.fold (fun price _ acc ->
        let bid_sz = get_sum_vol next_desired_bids price in
        let ask_sz = get_sum_vol next_desired_asks price in
        if ask_sz > bid_sz then (price, ask_sz - bid_sz) :: acc else acc
      ) ask_prices []
    in

    let desired_bids_reconcile = List.map (fun (p, sz) -> { Mm_utils.price = p; size = sz }) net_bids in
    let desired_asks_reconcile = List.map (fun (p, sz) -> { Mm_utils.price = p; size = sz }) net_asks in

    let active_bids = List.filter_map (fun (id, side, p, sz) ->
      if side = Buy then Some { Mm_utils.id; price = p; size = sz } else None
    ) state.active_orders in

    let active_asks = List.filter_map (fun (id, side, p, sz) ->
      if side = Sell then Some { Mm_utils.id; price = p; size = sz } else None
    ) state.active_orders in

    let bid_actions = Mm_utils.reconcile active_bids desired_bids_reconcile Buy in
    let ask_actions = Mm_utils.reconcile active_asks desired_asks_reconcile Sell in
    let raw_actions = bid_actions @ ask_actions in

    let rec apply_actions (acts_out, active_out, next_id) = function
      | [] -> (List.rev acts_out, active_out, next_id)
      | Mm_utils.Submit (p, sz, side) :: rest ->
          let oid = next_id in
          let new_active = (oid, side, p, sz) :: active_out in
          apply_actions (Mm_utils.Submit (p, sz, side) :: acts_out, new_active, next_id + 1) rest
      | Mm_utils.Cancel id :: rest ->
          let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
          apply_actions (Mm_utils.Cancel id :: acts_out, new_active, next_id) rest
      | Mm_utils.Modify (id, sz) :: rest ->
          (try
             let (_, side, p, _) = List.find (fun (oid, _, _, _) -> oid = id) active_out in
             let new_active = List.filter (fun (oid, _, _, _) -> oid <> id) active_out in
             let new_active = (next_id, side, p, sz) :: new_active in
             let cancel_act = Mm_utils.Cancel id in
             let submit_act = Mm_utils.Submit (p, sz, side) in
             apply_actions (submit_act :: cancel_act :: acts_out, new_active, next_id + 1) rest
           with Not_found ->
             apply_actions (acts_out, active_out, next_id) rest)
    in

    let (concrete_actions, next_active_orders, next_id) =
      apply_actions ([], state.active_orders, state.next_order_id) raw_actions
    in

    let next_state = {
      positions = next_positions;
      desired_bids = next_desired_bids;
      desired_asks = next_desired_asks;
      active_orders = next_active_orders;
      next_order_id = next_id;
    } in
    (next_state, concrete_actions)
end
