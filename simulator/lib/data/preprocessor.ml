open Models

let adapter_version = "lobster-ocaml-1.1.0"

let parse_lobster_time_ns time_str =
  let s = String.trim time_str in
  match String.split_on_char '.' s with
  | [secs_str; frac_str] ->
      let secs = Int64.of_string secs_str in
      let padded = (frac_str ^ "000000000") in
      let frac_9 = String.sub padded 0 9 in
      let frac_ns = Int64.of_string frac_9 in
      Int64.add (Int64.mul secs 1_000_000_000L) frac_ns
  | [secs_str] ->
      Int64.mul (Int64.of_string secs_str) 1_000_000_000L
  | _ -> 0L

let infer_symbol_from_path path =
  let base = Filename.basename path in
  match String.split_on_char '_' base with
  | sym :: _ when sym <> "" -> sym
  | _ -> "UNKNOWN"

type raw_order = { id : int64; size : int64; price : int64 }

let write_int64_le oc (v : int64) =
  let buf = Bytes.create 8 in
  Bytes.set_int64_le buf 0 v;
  output_bytes oc buf

let write_uint32_le oc (v : int) =
  let buf = Bytes.create 4 in
  Bytes.set_int32_le buf 0 (Int32.of_int v);
  output_bytes oc buf

let write_uint8 oc (v : int) =
  output_byte oc v

let write_int8 oc (v : int) =
  let b = if v < 0 then v + 256 else v in
  output_byte oc b

let parse_csv_line line =
  String.split_on_char ',' line |> List.map String.trim

let snapshot_reason = "Initial LOBSTER orderbook snapshot (synthetic order ID 10^12 + price)"

let preprocess_lobster_csv ?symbol ?canonical_jsonl_out ?canonical_limit ~message_csv ~orderbook_csv ~output_bin () =
  let sym = match symbol with Some s -> s | None -> infer_symbol_from_path message_csv in
  let ob_source_name = Filename.basename orderbook_csv in
  let msg_source_name = Filename.basename message_csv in
  let ob_ctx = Provenance.make_source_context ~source_file:ob_source_name ~adapter_version in
  let msg_ctx = Provenance.make_source_context ~source_file:msg_source_name ~adapter_version in
  let coq_snap_reason = Provenance.coq_string_of_ocaml snapshot_reason in
  let coq_adapter_ver = Provenance.coq_string_of_ocaml adapter_version in

  let jsonl_oc = Option.map open_out canonical_jsonl_out in
  let emitted_jsonl = ref 0 in
  let next_event_id = ref 0L in
  let emit_canonical (ev : Canonical_event.canonical_event) =
    match jsonl_oc with
    | None -> ()
    | Some joc ->
        let within_limit =
          match canonical_limit with
          | None -> true
          | Some lim -> !emitted_jsonl < lim
        in
        if within_limit then begin
          output_string joc (Canonical_event.to_json_string ev);
          output_char joc '\n';
          incr emitted_jsonl
        end
  in

  Printf.printf "Native OCaml Preprocessor: Parsing initial snapshot from %s...\n" orderbook_csv;
  let ask_map = Hashtbl.create 128 in
  let bid_map = Hashtbl.create 128 in

  if String.lowercase_ascii orderbook_csv <> "none" && Sys.file_exists orderbook_csv then begin
    let ic = open_in orderbook_csv in
    (try
      let first_line = input_line ic in
      close_in ic;
      let tokens = parse_csv_line first_line in
      let rec parse_tokens idx =
        if idx + 3 < List.length tokens then begin
          let ap = Int64.of_string (List.nth tokens idx) in
          let av = Int64.of_string (List.nth tokens (idx + 1)) in
          let bp = Int64.of_string (List.nth tokens (idx + 2)) in
          let bv = Int64.of_string (List.nth tokens (idx + 3)) in
          if ap > 0L && ap <> 9999999999L then begin
            let cur = try Hashtbl.find ask_map ap with Not_found -> 0L in
            Hashtbl.replace ask_map ap (Int64.add cur av)
          end;
          if bp > 0L && bp <> -9999999999L then begin
            let cur = try Hashtbl.find bid_map bp with Not_found -> 0L in
            Hashtbl.replace bid_map bp (Int64.add cur bv)
          end;
          parse_tokens (idx + 4)
        end
      in
      parse_tokens 0
    with End_of_file -> close_in ic)
  end;

  let synthetic_base = 1_000_000_000_000L in
  let asks = Hashtbl.fold (fun price size acc ->
    if size > 0L then { id = Int64.add synthetic_base price; size; price } :: acc else acc
  ) ask_map [] |> List.sort (fun a b -> Int64.compare a.price b.price) in

  let bids = Hashtbl.fold (fun price size acc ->
    if size > 0L then { id = Int64.add synthetic_base price; size; price } :: acc else acc
  ) bid_map [] |> List.sort (fun a b -> Int64.compare b.price a.price) in

  Printf.printf "Snapshot Parsed: %d initial asks, %d initial bids.\n" (List.length asks) (List.length bids);

  let make_snapshot_canonical (side : side) (ord : raw_order) : Canonical_event.canonical_event =
    next_event_id := Int64.succ !next_event_id;
    let base_prov =
      Provenance.create_record_with_context
        ob_ctx
        ~byte_offset:0L
        ~raw_event_code:0
        ~transformation:Provenance.Observed
        ~reason:""
    in
    let synth_lineage =
      Extracted_proofs.Provenance_extracted.append_record
        base_prov.lineage
        Provenance.Synthesized
        coq_adapter_ver
        coq_snap_reason
    in
    let prov = {
      base_prov with
      transformation = Provenance.Synthesized;
      reason = snapshot_reason;
      lineage = synth_lineage;
    } in
    Canonical_event.create_canonical_event
      ~side
      ~event_id:!next_event_id
      ~exchange_time_ns:0L
      ~receive_time_ns:0L
      ~symbol:sym
      ~event_type:Submit
      ~price:(Int64.to_int ord.price)
      ~size:(Int64.to_int ord.size)
      ~order_id:(Some (Int64.to_int ord.id))
      ~capability:Canonical_event.L3
      ~provenance:prov
      ()
  in

  let oc = open_out_bin output_bin in
  output_string oc "TVMS\x01";

  (* Default epoch timestamp for midnight *)
  let epoch_sec = 1735776000L in (* 2025-01-02 00:00:00 UTC *)
  write_int64_le oc epoch_sec;

  write_uint32_le oc (List.length asks);
  List.iter (fun ask ->
    let cev = make_snapshot_canonical Sell ask in
    emit_canonical cev;
    write_int64_le oc ask.id;
    write_int64_le oc ask.size;
    write_int64_le oc ask.price
  ) asks;

  write_uint32_le oc (List.length bids);
  List.iter (fun bid ->
    let cev = make_snapshot_canonical Buy bid in
    emit_canonical cev;
    write_int64_le oc bid.id;
    write_int64_le oc bid.size;
    write_int64_le oc bid.price
  ) bids;

  Printf.printf "Streaming market messages from %s into dense binary format...\n" message_csv;
  let msg_ic = open_in message_csv in
  let msg_count = ref 0 in
  (try
    while true do
      let line_offset = LargeFile.pos_in msg_ic in
      let line = input_line msg_ic in
      match parse_csv_line line with
      | time_str :: ev_str :: id_str :: sz_str :: px_str :: dir_str :: _ ->
          let time_ns = parse_lobster_time_ns time_str in
          if time_ns < 57600_000_000_000L then begin
            let ev_type_int = int_of_string ev_str in
            let id = Int64.of_string id_str in
            let size = Int64.of_string sz_str in
            let price = Int64.of_string px_str in
            let dir_int = int_of_string dir_str in

            next_event_id := Int64.succ !next_event_id;
            let prov =
              Provenance.create_record_with_context
                msg_ctx
                ~byte_offset:line_offset
                ~raw_event_code:ev_type_int
                ~transformation:Provenance.Observed
                ~reason:""
            in
            let ev_type = Option.value ~default:Unknown (event_type_of_int_opt ev_type_int) in
            let side_opt = side_of_int_opt dir_int in
            let cev =
              Canonical_event.create_canonical_event
                ?side:side_opt
                ~event_id:!next_event_id
                ~exchange_time_ns:time_ns
                ~receive_time_ns:time_ns
                ~symbol:sym
                ~event_type:ev_type
                ~price:(Int64.to_int price)
                ~size:(Int64.to_int size)
                ~order_id:(Some (Int64.to_int id))
                ~capability:Canonical_event.L3
                ~provenance:prov
                ()
            in
            emit_canonical cev;

            write_uint8 oc ev_type_int;
            write_int8 oc dir_int;
            write_int64_le oc cev.exchange_time_ns;
            write_int64_le oc id;
            write_int64_le oc size;
            write_int64_le oc price;
            incr msg_count
          end
      | _ -> ()
    done
  with End_of_file -> close_in msg_ic);

  close_out oc;
  (match jsonl_oc with
   | None -> ()
   | Some joc ->
       close_out joc;
       Printf.printf "Wrote %d canonical events with verified provenance to %s.\n"
         !emitted_jsonl (Option.get canonical_jsonl_out));
  Printf.printf "Native OCaml Preprocessing Complete! Written %d messages to %s.\n" !msg_count output_bin
