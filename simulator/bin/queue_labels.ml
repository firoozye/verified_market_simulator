(* Queue-position label generator.

   Replays an L3 (TVMS) feed through the verified engine and follows a sample of
   real resting orders ("probes") from submission until they fill, are cancelled,
   or the feed ends. For every event that changes the probe's price level it
   writes one CSV row containing

     - what an L2 observer sees (level volume, size of the change, kind of change,
       best quotes and their volumes, distance of the probe's price from the best), and
     - the L3 ground truth (exact volume ahead of the probe, and for cancels
       whether the cancelled order was ahead of the probe).

   The only ambiguous L2 event is a volume decrease without a trade print
   (kind C). Its label is 1 if the cancelled order was ahead of the probe, 0 if
   behind. Adds (A) go behind the probe; visible executions (T) come off the
   front; both are deterministic and carry label -1.

   Row kinds:
     J  probe joins (ahead = exact volume ahead at join)
     A  another order adds at the level              (behind the probe)
     T  visible execution of another order  (label 1 if ahead of the probe, 0 if behind)
     C  cancel / delete of another order              (label: 1 ahead, 0 behind)
     PT probe executed (partially or fully)
     PC probe partially cancelled
     X  probe deleted
     E  feed ended with the probe still resting (censored)

   Usage:
     queue_labels.exe <file.tvms> <out.csv> [-rate N] [-max-rank K] [-max-messages M]

   Priority is arrival order in the feed (VMS queue positions); compare with
   research/queue_position/lobster_labels.py --priority arrival.

   -rate N       follow roughly 1 in N submits (deterministic hash of the order id); default 5
   -join-start S / -join-end S  only follow orders submitted in [S, E) seconds after midnight;
                 default 34200 / 57600 (09:30-16:00)
   -max-rank K   only follow submits joining one of the K best levels on their side
                 (0 = at or better than the current best); default 4
   -max-messages M  stop after M messages (for quick tests)

   Output files are derived from licensed market data: write them under data/,
   which is git-ignored. *)

open Models
open Simulator_lib

module Q = Size_augmented_queue

type probe = {
  pid : int;
  pside : side;
  pprice : int;
  mutable psize : int;
}

let side_int = function Buy -> 1 | Sell -> -1

let level_volume (book : Market_book.t) side price =
  Market_book.level_volume book side price

let position_of (book : Market_book.t) side price oid =
  Market_book.order_position book side price oid

(* Number of price levels on [side] strictly better than [price], capped at [cap + 1]. *)
let level_rank (book : Market_book.t) side price cap =
  Market_book.level_rank book side price cap

let best_quotes (book : Market_book.t) =
  let bb, bbv = match Market_book.best_bid_opt book with
    | Some (p, v) -> (p, v) | None -> (0, 0) in
  let ba, bav = match Market_book.best_ask_opt book with
    | Some (p, v) -> (p, v) | None -> (0, 0) in
  (bb, bbv, ba, bav)

(* Deterministic sampling on the order id: low 32 bits of a multiplicative hash
   (unaffected by 63-bit wrap-around), high bits taken because ids can all be odd.
   Must match research/queue_position/lobster_labels.py. *)
let sampled rate oid =
  rate <= 1 || ((((oid * 0x9E3779B1) land 0xFFFFFFFF) lsr 7) mod rate) = 0

let () =
  let args = Array.to_list Sys.argv |> List.tl in
  let join_start = ref 34200.0 and join_end = ref 57600.0 in
  let rec parse pos rate rank maxm = function
    | "-rate" :: n :: rest -> parse pos (int_of_string n) rank maxm rest
    | "-max-rank" :: n :: rest -> parse pos rate (int_of_string n) maxm rest
    | "-max-messages" :: n :: rest -> parse pos rate rank (Some (int_of_string n)) rest
    | "-join-start" :: x :: rest -> join_start := float_of_string x; parse pos rate rank maxm rest
    | "-join-end" :: x :: rest -> join_end := float_of_string x; parse pos rate rank maxm rest
    | a :: rest -> parse (pos @ [a]) rate rank maxm rest
    | [] -> (pos, rate, rank, maxm)
  in
  let pos, rate, max_rank, max_messages = parse [] 5 4 None args in
  let js = int_of_float (!join_start *. 1e9) and je = int_of_float (!join_end *. 1e9) in
  let data_path, out_path = match pos with
    | [d; o] -> (d, o)
    | _ ->
        prerr_endline "usage: queue_labels.exe <file.tvms> <out.csv> [-rate N] [-max-rank K] [-max-messages M]";
        exit 2
  in
  let fd, size, buf = Tvms.mmap_file data_path in
  let hdr = Tvms.read_header buf size in
  let init = Tvms.read_initial_orders buf hdr in
  let init_book =
    match Market_book.safe_initialize_from_messages Market_book.empty init with
    | Ok b -> b
    | Error m ->
        invalid_arg
          (Printf.sprintf
             "Invalid or duplicate initial order in snapshot: id=%d price=%d size=%d"
             m.order.id m.order.price m.order.size)
  in
  let book = ref init_book in

  let oc = open_out_gen [Open_wronly; Open_creat; Open_trunc] 0o600 out_path in
  output_string oc
    "probe,t_ns,kind,side,price,d,q_level,probe_size,ahead,label,best_bid,best_bid_vol,best_ask,best_ask_vol,dist_best\n";

  (* Active probes, keyed by (side, price). *)
  let probes : (int * int, probe list) Hashtbl.t = Hashtbl.create 1024 in
  let key side price = (side_int side, price) in
  let get_probes side price =
    match Hashtbl.find_opt probes (key side price) with Some l -> l | None -> [] in
  let set_probes side price l =
    if l = [] then Hashtbl.remove probes (key side price)
    else Hashtbl.replace probes (key side price) l in

  let rows = Hashtbl.create 8 in
  let bump k = Hashtbl.replace rows k (1 + Option.value ~default:0 (Hashtbl.find_opt rows k)) in
  let c_ahead = ref 0 and c_total = ref 0 in
  let n_probes = ref 0 and rejected = ref 0 and processed = ref 0 in

  let emit p t kind d q_level ahead label b =
    let bb, bbv, ba, bav = best_quotes b in
    (* distance (price units) from the best price on the probe's side: cheap and L2-observable *)
    let dist = match p.pside with Buy -> bb - p.pprice | Sell -> p.pprice - ba in
    Printf.fprintf oc "%d,%d,%s,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n"
      p.pid t kind (side_int p.pside) p.pprice d q_level p.psize ahead label bb bbv ba bav dist;
    bump kind
  in

  let limit = match max_messages with Some m -> min m hdr.num_messages | None -> hdr.num_messages in
  let t0 = Unix.gettimeofday () in
  (try
    for k = 0 to limit - 1 do
      let msg = Tvms.read_message_at buf (hdr.initial_offset + k * Tvms.message_size) in
      let b = !book in
      let side = msg.direction and price = msg.order.price and oid = msg.order.id in
      let t = msg.time_ns in
      let lvl_probes = get_probes side price in

      (* Rows for probes already resting at the affected level: computed on the
         book BEFORE the message is applied. *)
      if lvl_probes <> [] then begin
        let q_level = level_volume b side price in
        let target = Market_book.find_order b oid in
        match msg.event_type with
        | Submit ->
            List.iter (fun p ->
              emit p t "A" msg.order.size q_level (position_of b side price p.pid) (-1) b)
              lvl_probes
        | ExecuteVisible | Cancel | Delete ->
            (match target with
             | None -> ()   (* unknown order: the engine ignores or rejects it *)
             | Some o ->
                 let d = match msg.event_type with
                   | Delete -> o.size
                   | _ -> min msg.order.size o.size in
                 List.iter (fun p ->
                   let ahead = position_of b side price p.pid in
                   if p.pid = oid then begin
                     let kind = match msg.event_type with
                       | ExecuteVisible -> "PT"
                       | Delete -> "X"
                       | _ -> if d >= o.size then "X" else "PC" in
                     emit p t kind d q_level ahead (-1) b
                   end else begin
                     match msg.event_type with
                     | ExecuteVisible ->
                         (* label 1 if the executed order was ahead (first in, first out) *)
                         let tpos = position_of b side price oid in
                         emit p t "T" d q_level ahead (if tpos < ahead then 1 else 0) b
                     | _ ->
                         let tpos = position_of b side price oid in
                         let label = if tpos < ahead then 1 else 0 in
                         incr c_total; if label = 1 then incr c_ahead;
                         emit p t "C" d q_level ahead label b
                   end)
                   lvl_probes)
        | _ -> ()
      end;

      (* Apply the message through the guarded verified engine. *)
      let (b', _delta, accepted) = Market_book.safe_process_message b msg in
      if not accepted then incr rejected;
      book := b';
      incr processed;

      (* Update probe sizes / drop probes that left the book. *)
      if lvl_probes <> [] then begin
        let still = List.filter (fun p ->
          match Market_book.find_order b' p.pid with
          | Some o -> p.psize <- o.size; true
          | None -> false) lvl_probes in
        set_probes side price still
      end;

      (* Possibly start following a new probe. *)
      if accepted && msg.event_type = Submit && js <= t && t < je && sampled rate oid
         && Market_book.mem_order b' oid
         && level_rank b side price max_rank <= max_rank then begin
        let p = { pid = oid; pside = side; pprice = price; psize = msg.order.size } in
        let ahead = position_of b' side price oid in
        emit p t "J" msg.order.size (level_volume b side price) ahead (-1) b';
        set_probes side price (p :: get_probes side price);
        incr n_probes
      end
    done
  with e -> close_out oc; Tvms.close_mmap fd; raise e);

  (* Censor probes still resting at the end of the feed. *)
  let b = !book in
  let t_end = if limit > 0 then
      Tvms.get_message_time_ns buf (hdr.initial_offset + (limit - 1) * Tvms.message_size) else 0 in
  Hashtbl.iter (fun _ l ->
    List.iter (fun p ->
      emit p t_end "E" 0 (level_volume b p.pside p.pprice)
        (position_of b p.pside p.pprice p.pid) (-1) b) l) probes;

  close_out oc;
  Tvms.close_mmap fd;
  let dt = Unix.gettimeofday () -. t0 in
  Printf.printf "messages processed: %d (rejected by guard: %d) in %.2f s (%.0f msg/s)\n"
    !processed !rejected dt (float !processed /. dt);
  Printf.printf "probes followed: %d (rate 1/%d, max rank %d)\n" !n_probes rate max_rank;
  Printf.printf "rows by kind:";
  List.iter (fun k -> Printf.printf " %s=%d" k (Option.value ~default:0 (Hashtbl.find_opt rows k)))
    ["J"; "A"; "T"; "C"; "PT"; "PC"; "X"; "E"];
  print_newline ();
  if !c_total > 0 then
    Printf.printf "ambiguous cancels: %d, fraction ahead of probe: %.3f\n"
      !c_total (float !c_ahead /. float !c_total)
