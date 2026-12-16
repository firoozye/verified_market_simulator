open Models
open Simulator_lib

let decode_dataset = Tvms.decode_dataset

let update_delta_hash h (d : Models.queue_position_delta) =
  let side_int = match d.side with Buy -> 1 | Sell -> 2 in
  let v = Int64.of_int (d.price * 1000003 + d.delta * 1009 + d.start_queue_position * 37 + side_int) in
  Int64.add (Int64.mul h 6364136223846793005L) v

let dump_positions_4c (b : List_types.book) =
  let dump_side map =
    Models.PriceMap.bindings map |> List.map (fun (p, lvl) -> (p, lvl.List_types.total_volume, List.rev lvl.List_types.queue_rev))
  in
  (Models.OrderMap.cardinal b.orders, dump_side b.bids, dump_side b.asks)

let dump_positions_tree (b : Market_book.t) =
  let dump_side side =
    List.rev (Market_book.fold_levels b side (fun p vol fifo acc -> (p, vol, fifo) :: acc) [])
  in
  (Market_book.order_count b, dump_side Models.Buy, dump_side Models.Sell)

(* Final book as CSV, for comparison with other engines (e.g. hftbacktest):
   <prefix>_levels.csv  side,price,volume,n_orders
   <prefix>_orders.csv  side,price,order_id,position   (arrival order within each level) *)
let write_book_csv prefix (n_orders, bids, asks) =
  let lv = open_out (prefix ^ "_levels.csv") and od = open_out (prefix ^ "_orders.csv") in
  output_string lv "side,price,volume,n_orders\n";
  output_string od "side,price,order_id,position\n";
  let dump name levels =
    List.iter (fun (p, vol, q) ->
      Printf.fprintf lv "%s,%d,%d,%d\n" name p vol (List.length q);
      List.iter (fun (oid, pos) -> Printf.fprintf od "%s,%d,%d,%d\n" name p oid pos) q)
      levels
  in
  dump "bid" bids;
  dump "ask" asks;
  close_out lv;
  close_out od;
  Printf.printf "DUMP_BOOK_CSV: %d orders, %d bid levels, %d ask levels -> %s_{levels,orders}.csv\n%!"
    n_orders (List.length bids) (List.length asks) prefix

let () =
  let path = ref "" in
  let variant = ref "4b" in
  let dump_ref_file = ref "" in
  let verify_dump_file = ref "" in
  let dump_csv = ref "" in
  let check_parity = ref false in
  let i = ref 1 in
  while !i < Array.length Sys.argv do
    if Sys.argv.(!i) = "--variant" && !i + 1 < Array.length Sys.argv then begin
      variant := Sys.argv.(!i + 1);
      incr i; incr i
    end else if Sys.argv.(!i) = "--data" && !i + 1 < Array.length Sys.argv then begin
      path := Sys.argv.(!i + 1);
      incr i; incr i
    end else if Sys.argv.(!i) = "--dump-ref" && !i + 1 < Array.length Sys.argv then begin
      dump_ref_file := Sys.argv.(!i + 1);
      check_parity := true;
      incr i; incr i
    end else if Sys.argv.(!i) = "--verify-dump" && !i + 1 < Array.length Sys.argv then begin
      verify_dump_file := Sys.argv.(!i + 1);
      check_parity := true;
      incr i; incr i
    end else if Sys.argv.(!i) = "--dump-book-csv" && !i + 1 < Array.length Sys.argv then begin
      dump_csv := Sys.argv.(!i + 1);
      check_parity := true;
      incr i; incr i
    end else if Sys.argv.(!i) = "--check-parity" || Sys.argv.(!i) = "--parity" then begin
      check_parity := true;
      incr i
    end else if not (String.starts_with ~prefix:"-" Sys.argv.(!i)) && !path = "" then begin
      path := Sys.argv.(!i);
      incr i
    end else incr i
  done;

  if !path = "" then begin
    Printf.eprintf "Usage: bench_ablation_head.exe <dataset.bin> --variant <4a|4b|4c|5a|5b|5c> [--check-parity] [--dump-book-csv <prefix>]\n";
    exit 1
  end;
  let path = !path in

  let (init, msgs, n, decode_cpu, decode_wall) = decode_dataset path in
  Printf.printf "DECODE: cpu %.3fs | wall %.3fs | %d messages\n%!" decode_cpu decode_wall n;

  if !check_parity then begin
    (* Run ground truth reference (Row 4c: Extracted list queue) *)
    let l0 = List.fold_left Market_book_list.process_initial_order Market_book_list.empty0 init in
    let ref_dhash = ref 0L in
    let ref_b = Array.fold_left (fun b m ->
      let (b', d) = Market_book_list.process_message b m in
      ref_dhash := update_delta_hash !ref_dhash d;
      b'
    ) l0 msgs in
    let (ref_orders, ref_bids, ref_asks) = dump_positions_4c ref_b in

    if !dump_ref_file <> "" then begin
      let oc = open_out_bin !dump_ref_file in
      Marshal.to_channel oc (ref_orders, ref_bids, ref_asks) [];
      close_out oc;
      Printf.printf "DUMP_REF: saved reference book to %s\n%!" !dump_ref_file
    end;

    let (v_orders, v_bids, v_asks, v_dhash) =
      if !verify_dump_file <> "" then begin
        let ic = open_in_bin !verify_dump_file in
        let (vo, vb, va) = Marshal.from_channel ic in
        close_in ic;
        (vo, vb, va, !ref_dhash)
      end else match !variant with
      | "4c" ->
          (ref_orders, ref_bids, ref_asks, !ref_dhash)
      | "4a" ->
          let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
          let dhash = ref 0L in
          let b = Array.fold_left (fun b m ->
            let (b', d) = Market_book.process_message_unchecked b m in
            dhash := update_delta_hash !dhash d;
            b'
          ) b0 msgs in
          let (o, bi, ak) = dump_positions_tree b in
          (o, bi, ak, !dhash)
      | "4b" ->
          let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
          let dhash = ref 0L in
          let b = Array.fold_left (fun b m ->
            let (b', d) = Market_book.process_message b m in
            dhash := update_delta_hash !dhash d;
            b'
          ) b0 msgs in
          let (o, bi, ak) = dump_positions_tree b in
          (o, bi, ak, !dhash)
      | "5a" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5a_list.process_initial_order Ablation_baselines.Baseline_5a_list.empty init in
          let dhash = ref 0L in
          let b = Array.fold_left (fun b m ->
            let (b', d) = Ablation_baselines.Baseline_5a_list.process_message b m in
            dhash := update_delta_hash !dhash d;
            b'
          ) b0 msgs in
          let (o, bi, ak) = Ablation_baselines.Baseline_5a_list.dump_positions b in
          (o, bi, ak, !dhash)
      | "5b" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5b_ondemand.process_initial_order Ablation_baselines.Baseline_5b_ondemand.empty init in
          let dhash = ref 0L in
          let b = Array.fold_left (fun b m ->
            let (b', d) = Ablation_baselines.Baseline_5b_ondemand.process_message b m in
            dhash := update_delta_hash !dhash d;
            b'
          ) b0 msgs in
          let (o, bi, ak) = Ablation_baselines.Baseline_5b_ondemand.dump_positions b in
          (o, bi, ak, !dhash)
      | "5c" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5c_tree.process_initial_order Ablation_baselines.Baseline_5c_tree.empty init in
          let dhash = ref 0L in
          let b = Array.fold_left (fun b m ->
            let (b', d) = Ablation_baselines.Baseline_5c_tree.process_message b m in
            dhash := update_delta_hash !dhash d;
            b'
          ) b0 msgs in
          let (o, bi, ak) = Ablation_baselines.Baseline_5c_tree.dump_positions b in
          (o, bi, ak, !dhash)
      | other ->
          failwith ("Unknown variant for HEAD binary: " ^ other)
    in

    if !dump_csv <> "" then write_book_csv !dump_csv (v_orders, v_bids, v_asks);

    if !verify_dump_file <> "" then begin
      let orders_match = (ref_orders = v_orders) in
      let bids_match = (ref_bids = v_bids) in
      let asks_match = (ref_asks = v_asks) in
      let passed = orders_match && bids_match && asks_match in
      Printf.printf "PARITY: %s (variant=%s orders=%d/%d bids=%b asks=%b delta_hash=n/a)\n%!"
        (if passed then "PASS" else "FAIL")
        !variant v_orders ref_orders bids_match asks_match;
      if not passed then begin
        Printf.printf "PARITY_DETAIL: orders_match=%b bids_match=%b asks_match=%b delta_hash_match=n/a\n%!"
          orders_match bids_match asks_match;
      end
    end else begin
      let orders_match = (ref_orders = v_orders) in
      let bids_match = (ref_bids = v_bids) in
      let asks_match = (ref_asks = v_asks) in
      let dhash_match = (ref_dhash = ref v_dhash) in
      let passed = orders_match && bids_match && asks_match && dhash_match in

      Printf.printf "PARITY: %s (variant=%s orders=%d/%d bids=%b asks=%b delta_hash=%016Lx/%016Lx)\n%!"
        (if passed then "PASS" else "FAIL")
        !variant v_orders ref_orders bids_match asks_match v_dhash !ref_dhash;
      if not passed then begin
        Printf.printf "PARITY_DETAIL: orders_match=%b bids_match=%b asks_match=%b delta_hash_match=%b\n%!"
          orders_match bids_match asks_match dhash_match;
        (* Replay up to first delta mismatch *)
        let l0 = List.fold_left Market_book_list.process_initial_order Market_book_list.empty0 init in
        let step_ref = ref l0 in
        let mismatch_printed = ref false in
      (match !variant with
       | "5a" ->
           let cur = ref (List.fold_left Ablation_baselines.Baseline_5a_list.process_initial_order Ablation_baselines.Baseline_5a_list.empty init) in
           Array.iteri (fun idx m ->
             let (next_r, dr) = Market_book_list.process_message !step_ref m in
             let (next_v, dv) = Ablation_baselines.Baseline_5a_list.process_message !cur m in
             step_ref := next_r; cur := next_v;
             if not !mismatch_printed && dr <> dv then begin
               Printf.printf "FIRST DELTA MISMATCH at msg %d: ev=%d id=%d price=%d size=%d\n%!"
                 idx (match m.event_type with Submit -> 1 | Cancel -> 2 | Delete -> 3 | ExecuteVisible -> 4 | ExecuteHidden -> 5 | _ -> 0) m.order.id m.order.price m.order.size;
               Printf.printf "  REF: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dr.side with Buy -> 1 | Sell -> -1) dr.price dr.delta dr.start_queue_position;
               Printf.printf "  VAR: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dv.side with Buy -> 1 | Sell -> -1) dv.price dv.delta dv.start_queue_position;
               mismatch_printed := true
             end
           ) msgs
        | "5b" ->
           let cur = ref (List.fold_left Ablation_baselines.Baseline_5b_ondemand.process_initial_order Ablation_baselines.Baseline_5b_ondemand.empty init) in
           Array.iteri (fun idx m ->
             let (next_r, dr) = Market_book_list.process_message !step_ref m in
             let (next_v, dv) = Ablation_baselines.Baseline_5b_ondemand.process_message !cur m in
             step_ref := next_r; cur := next_v;
             if not !mismatch_printed && dr <> dv then begin
               Printf.printf "FIRST DELTA MISMATCH at msg %d: ev=%d id=%d price=%d size=%d\n%!"
                 idx (match m.event_type with Submit -> 1 | Cancel -> 2 | Delete -> 3 | ExecuteVisible -> 4 | ExecuteHidden -> 5 | _ -> 0) m.order.id m.order.price m.order.size;
               Printf.printf "  REF: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dr.side with Buy -> 1 | Sell -> -1) dr.price dr.delta dr.start_queue_position;
               Printf.printf "  VAR: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dv.side with Buy -> 1 | Sell -> -1) dv.price dv.delta dv.start_queue_position;
               mismatch_printed := true
             end
           ) msgs
        | "5c" ->
           let cur = ref (List.fold_left Ablation_baselines.Baseline_5c_tree.process_initial_order Ablation_baselines.Baseline_5c_tree.empty init) in
           Array.iteri (fun idx m ->
             let (next_r, dr) = Market_book_list.process_message !step_ref m in
             let (next_v, dv) = Ablation_baselines.Baseline_5c_tree.process_message !cur m in
             step_ref := next_r; cur := next_v;
             if not !mismatch_printed && dr <> dv then begin
               Printf.printf "FIRST DELTA MISMATCH at msg %d: ev=%d id=%d price=%d size=%d\n%!"
                 idx (match m.event_type with Submit -> 1 | Cancel -> 2 | Delete -> 3 | ExecuteVisible -> 4 | ExecuteHidden -> 5 | _ -> 0) m.order.id m.order.price m.order.size;
               Printf.printf "  REF: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dr.side with Buy -> 1 | Sell -> -1) dr.price dr.delta dr.start_queue_position;
               Printf.printf "  VAR: side=%d price=%d delta=%d start_pos=%d\n%!"
                 (match dv.side with Buy -> 1 | Sell -> -1) dv.price dv.delta dv.start_queue_position;
               mismatch_printed := true
             end
           ) msgs
       | _ -> ())
    end
    end
  end else begin
    Gc.full_major ();
    let st0 = Gc.stat () in
    let w0 = Gc.minor_words () and t0 = Unix.gettimeofday () and c0 = Sys.time () in
    let () =
      match !variant with
      | "4c" ->
          let l0 = List.fold_left Market_book_list.process_initial_order Market_book_list.empty0 init in
          ignore (Array.fold_left (fun b m -> fst (Market_book_list.process_message b m)) l0 msgs)
      | "4a" ->
          let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
          ignore (Array.fold_left (fun b m -> fst (Market_book.process_message_unchecked b m)) b0 msgs)
      | "4b" ->
          let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
          ignore (Array.fold_left (fun b m -> fst (Market_book.process_message b m)) b0 msgs)
      | "5a" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5a_list.process_initial_order Ablation_baselines.Baseline_5a_list.empty init in
          ignore (Array.fold_left (fun b m -> fst (Ablation_baselines.Baseline_5a_list.process_message b m)) b0 msgs)
      | "5b" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5b_ondemand.process_initial_order Ablation_baselines.Baseline_5b_ondemand.empty init in
          ignore (Array.fold_left (fun b m -> fst (Ablation_baselines.Baseline_5b_ondemand.process_message b m)) b0 msgs)
      | "5c" ->
          let b0 = List.fold_left Ablation_baselines.Baseline_5c_tree.process_initial_order Ablation_baselines.Baseline_5c_tree.empty init in
          ignore (Array.fold_left (fun b m -> fst (Ablation_baselines.Baseline_5c_tree.process_message b m)) b0 msgs)
      | other ->
          failwith ("Unknown variant: " ^ other)
    in
    let c1 = Sys.time () and t1 = Unix.gettimeofday () and w1 = Gc.minor_words () in
    let st1 = Gc.stat () in
    let user_cpu = c1 -. c0 in
    let wall = t1 -. t0 in
    let msg_sec = float n /. user_cpu in
    let words_msg = (w1 -. w0) /. float n in
    let major_gcs = st1.major_collections - st0.major_collections in
    Printf.printf "RUN: variant=%-4s cpu=%7.4fs wall=%7.4fs throughput=%8.0f msg/s words/msg=%5.1f major_gcs=%d\n%!"
      !variant user_cpu wall msg_sec words_msg major_gcs
  end
