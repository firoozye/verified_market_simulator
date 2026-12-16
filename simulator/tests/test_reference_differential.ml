open Models
open Simulator_lib

(* Differential test: the extracted Rocq kernel against the independent hand-written
   Reference_engine, on a random stream of submits, partial cancels, deletes and
   visible executions. After every message it compares
     - price levels and their volumes,
     - the queue position of every resting order at every level,
     - the queue-position delta the kernel returned, against the value computed
       from the reference book as it stood before the message. *)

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
  let emit event_type (target : active_info) size i =
    events := { event_type; direction = target.side; time_ns = 1000000 + i;
                order = { id = target.id; size; price = target.price } } :: !events in
  let reduce (target : active_info) qty =
    let rem_size = target.size - qty in
    if rem_size <= 0 then
      active_orders := List.filter (fun o -> o.id <> target.id) !active_orders
    else
      active_orders := List.map (fun o -> if o.id = target.id then { o with size = rem_size } else o) !active_orders in
  let pick () = List.nth !active_orders (Random.int (List.length !active_orders)) in

  for i = 1 to num_events do
    let event_choice = Random.int 10 in
    if event_choice < 5 || !active_orders = [] then begin
      let id = !next_id in
      incr next_id;
      let side = random_direction () in
      let price = base_price + (Random.int 10 - 5) * 10 in
      let size = (Random.int 20 + 1) * 100 in
      let o = { id; side; price; size } in
      active_orders := o :: !active_orders;
      emit Submit o size i
    end else if event_choice < 7 then begin
      let target = pick () in
      let qty = min target.size ((Random.int 5 + 1) * 100) in
      reduce target qty;
      emit Cancel target qty i
    end else if event_choice < 9 then begin
      (* An execution may be for more than the resting size; both engines cap it. *)
      let target = pick () in
      let qty = (Random.int 25 + 1) * 100 in
      reduce target qty;
      emit ExecuteVisible target qty i
    end else begin
      let target = pick () in
      reduce target target.size;
      emit Delete target 0 i
    end
  done;
  List.rev !events

(* Levels as (price, volume, [(order id, queue position)]), best price first. *)
let reference_levels (levels : Reference_engine.ref_price_level list) =
  List.map (fun (lvl : Reference_engine.ref_price_level) ->
    let _, queue =
      List.fold_left (fun (pos, acc) (o : Reference_engine.ref_order) -> (pos + o.size, (o.id, pos) :: acc))
        (0, []) lvl.orders in
    (lvl.price, lvl.total_volume, List.rev queue)) levels

let extracted_levels bindings =
  List.map (fun (p, (lvl : Models.price_level)) ->
    (p, lvl.total_volume, List.rev (Size_augmented_queue.queue_rev_list lvl.queue_rev))) bindings

(* The delta the kernel should return for [msg], computed from the reference book. *)
let expected_delta (ref_b : Reference_engine.ref_book) msg =
  match msg.event_type with
  | Cancel | Delete | ExecuteVisible ->
      (match Models.OrderMap.find_opt msg.order.id ref_b.orders with
       | None -> None
       | Some (target : Reference_engine.ref_order) ->
           let removed = if msg.event_type = Delete then target.size else min msg.order.size target.size in
           let levels = if target.side = Buy then ref_b.bids else ref_b.asks in
           let lvl = List.find (fun (l : Reference_engine.ref_price_level) -> l.price = target.price) levels in
           let rec position pos = function
             | [] -> assert false
             | (o : Reference_engine.ref_order) :: rest -> if o.id = target.id then pos else position (pos + o.size) rest in
           Some { side = target.side; price = target.price; delta = - removed;
                  start_queue_position = position 0 lvl.orders })
  | _ ->
      Some { side = msg.direction; price = msg.order.price; delta = 0; start_queue_position = 0 }

let string_of_event msg =
  Printf.sprintf "type=%s side=%s id=%d price=%d size=%d"
    (match msg.event_type with
     | Submit -> "Submit" | Cancel -> "Cancel" | Delete -> "Delete"
     | ExecuteVisible -> "ExecuteVisible" | _ -> "Other")
    (match msg.direction with Buy -> "Buy" | Sell -> "Sell") msg.order.id msg.order.price msg.order.size

let string_of_levels levels =
  String.concat "; " (List.map (fun (p, v, q) ->
    Printf.sprintf "%d vol %d [%s]" p v
      (String.concat ", " (List.map (fun (id, pos) -> Printf.sprintf "%d@%d" id pos) q))) levels)

let string_of_delta (d : Models.queue_position_delta) =
  Printf.sprintf "{side=%s price=%d delta=%d start=%d}"
    (match d.side with Buy -> "Buy" | Sell -> "Sell") d.price d.delta d.start_queue_position

let test_differential_parity () =
  Printf.printf "=== Running Reference vs Extracted Rocq Differential Property Tests ===\n";
  let num_events = 2500 in
  let messages = generate_random_sequence num_events in

  let ref_b = ref Reference_engine.empty in
  let ext_b = ref Market_book.empty in
  let counts = Hashtbl.create 8 in
  let deltas_checked = ref 0 and positions_checked = ref 0 in

  List.iteri (fun i msg ->
    let name = (match msg.event_type with
      | Submit -> "Submit" | Cancel -> "Cancel" | Delete -> "Delete"
      | ExecuteVisible -> "ExecuteVisible" | _ -> "Other") in
    Hashtbl.replace counts name (1 + Option.value ~default:0 (Hashtbl.find_opt counts name));

    let expected = expected_delta !ref_b msg in
    ref_b := Reference_engine.process_message !ref_b msg;
    let (next_ext_b, delta) = Market_book.process_message !ext_b msg in
    ext_b := next_ext_b;

    (match expected with
     | Some e when e <> delta ->
         Printf.printf "DELTA MISMATCH AT STEP %d! Event: %s\nExpected %s\nKernel   %s\n"
           i (string_of_event msg) (string_of_delta e) (string_of_delta delta);
         assert false
     | Some _ -> incr deltas_checked
     | None -> ());

    let check side_name ref_levels ext_levels =
      if ref_levels <> ext_levels then begin
        Printf.printf "MISMATCH AT STEP %d on %s! Event: %s\nRef: %s\nExt: %s\n"
          i side_name (string_of_event msg) (string_of_levels ref_levels) (string_of_levels ext_levels);
        assert false
      end;
      List.iter (fun (_, _, q) -> positions_checked := !positions_checked + List.length q) ref_levels in
    let extracted_side_levels side =
      let acc = Market_book.fold_levels !ext_b side (fun p vol fifo a ->
        (p, vol, fifo) :: a
      ) [] in
      match side with
      | Models.Buy -> acc
      | Models.Sell -> List.rev acc
    in
    check "bids" (reference_levels !ref_b.bids) (extracted_side_levels Models.Buy);
    check "asks" (reference_levels !ref_b.asks) (extracted_side_levels Models.Sell)
  ) messages;

  let count name = Option.value ~default:0 (Hashtbl.find_opt counts name) in
  Printf.printf "  [PASS] %d random events executed (%d Submit, %d Cancel, %d ExecuteVisible, %d Delete). Reference engine and extracted Rocq kernel agree on every price level, volume and queue position after every event (%d position comparisons) and on every returned delta (%d).\n"
    num_events (count "Submit") (count "Cancel") (count "ExecuteVisible") (count "Delete")
    !positions_checked !deltas_checked

let () =
  test_differential_parity ()
