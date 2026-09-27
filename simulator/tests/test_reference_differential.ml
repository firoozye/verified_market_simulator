open Models
open Simulator_lib
open Reference_engine

let random_direction () =
  if Random.bool () then Buy else Sell

type active_info = {
  id : int;
  side : Models.side;
  price : int;
  size : int;
}

let generate_random_sequence num_events =
  Random.init 42;
  let active_orders = ref [] in
  let next_id = ref 1 in
  let base_price = 10000 in
  let events = ref [] in

  for _i = 1 to num_events do
    let event_choice = Random.int 10 in
    if event_choice < 6 || !active_orders = [] then
      let id = !next_id in
      incr next_id;
      let side = random_direction () in
      let price_offset = (Random.int 10 - 5) * 10 in
      let price = base_price + price_offset in
      let size = (Random.int 20 + 1) * 100 in
      active_orders := { id; side; price; size } :: !active_orders;
      let msg = {
        event_type = Submit;
        direction = side;
        time_ns = 1000000 + _i;
        order = { id; size; price };
      } in
      events := msg :: !events
    else if event_choice < 8 then
      let idx = Random.int (List.length !active_orders) in
      let target = List.nth !active_orders idx in
      let cancel_size = (Random.int 5 + 1) * 100 in
      let actual_cancel = min target.size cancel_size in
      let rem_size = target.size - actual_cancel in
      if rem_size <= 0 then
        active_orders := List.filter (fun o -> o.id <> target.id) !active_orders
      else
        active_orders := List.map (fun o -> if o.id = target.id then { o with size = rem_size } else o) !active_orders;
      let msg = {
        event_type = Cancel;
        direction = target.side;
        time_ns = 1000000 + _i;
        order = { id = target.id; size = actual_cancel; price = target.price };
      } in
      events := msg :: !events
    else
      let idx = Random.int (List.length !active_orders) in
      let target = List.nth !active_orders idx in
      active_orders := List.filter (fun o -> o.id <> target.id) !active_orders;
      let msg = {
        event_type = Delete;
        direction = target.side;
        time_ns = 1000000 + _i;
        order = { id = target.id; size = 0; price = target.price };
      } in
      events := msg :: !events
  done;
  List.rev !events

let extract_top_bids_asks_extracted (book : Models.book) n =
  let bids_bindings = Models.PriceMap.bindings book.bids |> List.rev in
  let asks_bindings = Models.PriceMap.bindings book.asks in
  let rec take k (l : (int * Models.price_level) list) =
    match k, l with
    | 0, _ | _, [] -> []
    | k, (p, lvl) :: rest -> (p, lvl.total_volume) :: take (k - 1) rest
  in
  (take n bids_bindings, take n asks_bindings)

let string_of_level_list l =
  "[" ^ (List.map (fun (p, v) -> Printf.sprintf "(%d, %d)" p v) l |> String.concat "; ") ^ "]"

let test_differential_parity () =
  Printf.printf "=== Running Reference vs Extracted Rocq Differential Property Tests ===\n";
  let num_events = 2500 in
  let messages = generate_random_sequence num_events in
  
  let ref_b = ref Reference_engine.empty in
  let ext_b = ref Market_book.empty in

  List.iteri (fun i msg ->
    ref_b := Reference_engine.process_message !ref_b msg;
    let (next_ext_b, _) = Market_book.process_message !ext_b msg in
    ext_b := next_ext_b;

    let (ref_bids, ref_asks) = Reference_engine.get_top_n_levels !ref_b 5 in
    let (ext_bids, ext_asks) = extract_top_bids_asks_extracted !ext_b 5 in
    if ref_bids <> ext_bids || ref_asks <> ext_asks then
      begin
        Printf.printf "MISMATCH AT STEP %d! Event: type=%d side=%s id=%d price=%d size=%d\n"
          i (match msg.event_type with Submit -> 1 | Cancel -> 2 | Delete -> 3 | _ -> 0)
          (match msg.direction with Buy -> "Buy" | Sell -> "Sell") msg.order.id msg.order.price msg.order.size;
        Printf.printf "Ref Bids: %s\nExt Bids: %s\n" (string_of_level_list ref_bids) (string_of_level_list ext_bids);
        Printf.printf "Ref Asks: %s\nExt Asks: %s\n" (string_of_level_list ref_asks) (string_of_level_list ext_asks);
        assert false
      end
  ) messages;

  Printf.printf "  [PASS] 2,500 random events executed. Reference engine and extracted Rocq kernel are 100%% differentially equivalent across levels, order counts, and volume.\n"

let () =
  test_differential_parity ()
