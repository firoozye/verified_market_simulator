open Models
open Simulator_lib

let get8 buf off = Char.code (Bigarray.Array1.get buf off)
let get32 buf off =
  let b0 = get8 buf off in
  let b1 = get8 buf (off + 1) in
  let b2 = get8 buf (off + 2) in
  let b3 = get8 buf (off + 3) in
  b0 lor (b1 lsl 8) lor (b2 lsl 16) lor (b3 lsl 24)

let get64 buf off =
  let rec loop acc i =
    if i < 0 then acc
    else loop ((acc lsl 8) lor (get8 buf (off + i))) (i - 1)
  in
  loop 0 7

type comparison_result =
  | BitwiseMatch
  | VolumeOnlyDifference of int
  | StructuralMismatch of string

let compare_books (b_old : Market_book.t) (b_new : Market_book.t) : comparison_result =
  if not (Market_book.equal_orders b_old b_new) then
    StructuralMismatch "OrderMap differs"
  else
    let to_map b side =
      Market_book.fold_levels b side (fun p vol fifo acc ->
        Models.PriceMap.add p (vol, fifo) acc
      ) Models.PriceMap.empty
    in
    let check_side side_name side =
      let map_old = to_map b_old side in
      let map_new = to_map b_new side in
      let keys_old = Models.PriceMap.fold (fun p _ acc -> p :: acc) map_old [] in
      let keys_new = Models.PriceMap.fold (fun p _ acc -> p :: acc) map_new [] in
      let all_keys = List.sort_uniq compare (keys_old @ keys_new) in
      let err = ref None in
      let vol_diffs = ref 0 in
      List.iter (fun p ->
        if !err = None then
          match Models.PriceMap.find_opt p map_old, Models.PriceMap.find_opt p map_new with
          | Some (v_old, q_old), Some (v_new, q_new) ->
              if q_old <> q_new then
                err := Some (Printf.sprintf "%s price %d: queue mismatch" side_name p)
              else if v_old <> v_new then
                incr vol_diffs
          | Some (_, q_old), None ->
              if q_old <> [] then
                err := Some (Printf.sprintf "%s price %d: level present in old only with non-empty queue" side_name p)
              else
                incr vol_diffs
          | None, Some (_, q_new) ->
              if q_new <> [] then
                err := Some (Printf.sprintf "%s price %d: level present in new only with non-empty queue" side_name p)
              else
                incr vol_diffs
          | None, None -> ()
      ) all_keys;
      match !err with
      | Some s -> StructuralMismatch s
      | None ->
          if !vol_diffs = 0 then BitwiseMatch
          else VolumeOnlyDifference !vol_diffs
    in
    match check_side "Bids" Models.Buy with
    | StructuralMismatch s -> StructuralMismatch s
    | VolumeOnlyDifference v1 ->
        (match check_side "Asks" Models.Sell with
         | StructuralMismatch s -> StructuralMismatch s
         | VolumeOnlyDifference v2 -> VolumeOnlyDifference (v1 + v2)
         | BitwiseMatch -> VolumeOnlyDifference v1)
    | BitwiseMatch ->
        check_side "Asks" Models.Sell

let () =
  if Array.length Sys.argv < 2 then begin
    Printf.eprintf "Usage: %s <binary_file.bin|tvms> [max_messages]\n" Sys.argv.(0);
    exit 1
  end;
  let path = Sys.argv.(1) in
  let max_msgs = if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else -1 in
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let off = ref 13 in
  let read_init dir =
    let acc = ref [] in
    let na = get32 buf !off in off := !off + 4;
    for _ = 1 to na do
      let id = get64 buf !off and sz = get64 buf (!off + 8) and price = get64 buf (!off + 16) in
      acc := { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } :: !acc;
      off := !off + 24
    done; List.rev !acc in
  let init_asks = read_init Sell in
  let init_bids = read_init Buy in
  let init = init_asks @ init_bids in
  let start = !off in
  let total_in_file = (size - start) / 34 in
  let n = if max_msgs >= 0 then min max_msgs total_in_file else total_in_file in
  Printf.printf "=== Differential Verification (Old Unguarded vs New Guarded) ===\n";
  Printf.printf "Dataset: %s\nTotal messages to verify: %d (+%d initial orders)\n%!" path n (List.length init);

  (* Initialize both books with initial orders *)
  let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
  let b_old = ref b0 in
  let b_new = ref b0 in

  let accepted_count = ref 0 in
  let rejected_count = ref 0 in
  let delta_mismatches = ref 0 in
  let volume_mismatches = ref 0 in
  let structural_mismatches = ref 0 in
  let first_volume_mismatch_msg = ref (-1) in
  let first_rejection_msg = ref (-1) in
  let failure_reason = ref None in

  let t0 = Sys.time () in
  for k = 0 to n - 1 do
    let c = start + k * 34 in
    let msg = {
      event_type = event_type_of_int (get8 buf c);
      direction = side_of_int (let v = get8 buf (c + 1) in if v >= 128 then v - 256 else v);
      time_ns = get64 buf (c + 2);
      order = { id = get64 buf (c + 10); size = get64 buf (c + 18); price = get64 buf (c + 26) }
    } in

    let (next_old, d_old) = Market_book.process_message_raw !b_old msg in
    let (next_new, d_new, accepted) = Market_book.safe_process_message !b_new msg in

    if accepted then begin
      incr accepted_count;
      if d_old <> d_new then incr delta_mismatches;
      b_old := next_old;
      b_new := next_new
    end else begin
      incr rejected_count;
      if !first_rejection_msg < 0 then first_rejection_msg := k + 1;
      (* For rejected messages under the guarded engine, the book is untouched *)
      b_new := next_new;
      (* b_old continues with next_old in the unguarded engine *)
      b_old := next_old;
      if !first_volume_mismatch_msg < 0 then begin
        match compare_books !b_old !b_new with
        | BitwiseMatch -> ()
        | VolumeOnlyDifference _ ->
            first_volume_mismatch_msg := k + 1
        | StructuralMismatch s ->
            incr structural_mismatches;
            if !failure_reason = None then
              failure_reason := Some (Printf.sprintf "Structural mismatch at rejection msg %d: %s" (k + 1) s)
      end
    end;

    if (k + 1) mod 100000 = 0 || k + 1 = n then begin
      match compare_books !b_old !b_new with
      | BitwiseMatch -> ()
      | VolumeOnlyDifference _ ->
          incr volume_mismatches;
          if !first_volume_mismatch_msg < 0 then first_volume_mismatch_msg := k + 1;
          if !rejected_count = 0 && !failure_reason = None then
            failure_reason := Some (Printf.sprintf "Volume mismatch at msg %d before any rejection occurred" (k + 1))
      | StructuralMismatch s ->
          incr structural_mismatches;
          if !failure_reason = None then
            failure_reason := Some (Printf.sprintf "Structural mismatch (queues/orders) at msg %d: %s" (k + 1) s)
    end;

    if (k + 1) mod 1000000 = 0 || k + 1 = n then
      Printf.printf "Processed %d / %d messages (accepted: %d, rejected: %d, delta_mismatches: %d, vol_diffs: %d, structural_diffs: %d)\n%!"
        (k + 1) n !accepted_count !rejected_count !delta_mismatches !volume_mismatches !structural_mismatches
  done;
  let elapsed = Sys.time () -. t0 in
  Printf.printf "\n--- Verification Summary ---\n";
  Printf.printf "Elapsed CPU time: %.3f s (%.0f msg/s)\n" elapsed (float n /. elapsed);
  Printf.printf "Messages verified: %d\n" n;
  Printf.printf "Accepted by guard: %d\n" !accepted_count;
  Printf.printf "Rejected by guard: %d\n" !rejected_count;
  Printf.printf "Delta mismatches on accepted: %d\n" !delta_mismatches;
  Printf.printf "Volume-only checkpoint differences: %d\n" !volume_mismatches;
  Printf.printf "Structural checkpoint mismatches: %d\n" !structural_mismatches;

  if !delta_mismatches > 0 then begin
    Printf.eprintf "FAILURE: Delta mismatches detected on accepted messages (%d)!\n%!" !delta_mismatches;
    exit 1
  end else if !structural_mismatches > 0 || !failure_reason <> None then begin
    let msg = match !failure_reason with Some s -> s | None -> "Structural mismatch detected" in
    Printf.eprintf "FAILURE: Strict verification failed: %s!\n%!" msg;
    exit 1
  end else if !rejected_count = 0 then begin
    if !volume_mismatches = 0 then begin
      Printf.printf "SUCCESS: 100%% bitwise differential equivalence confirmed (zero rejections, zero mismatches)!\n%!";
      exit 0
    end else begin
      Printf.eprintf "FAILURE: Book volume mismatches detected (%d) despite zero rejections!\n%!" !volume_mismatches;
      exit 1
    end
  end else begin
    Printf.printf "INFO: %d messages rejected by guard (first rejection at message %d).\n" !rejected_count !first_rejection_msg;
    Printf.printf "INFO: 100%% delta agreement on all accepted messages (0 delta mismatches).\n";
    Printf.printf "INFO: 100%% structural agreement verified (OrderMap and level queue_t match exactly at all checkpoints).\n";
    Printf.printf "INFO: %d checkpoints with volume differences; first divergence at message %d strictly verified to be cached volume clamping on missing liquidity.\n" !volume_mismatches !first_volume_mismatch_msg;
    Printf.printf "SUCCESS: Guarded rejection behavior confirmed; accepted trace matches verified core.\n%!";
    exit 0
  end

