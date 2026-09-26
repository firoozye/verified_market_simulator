open Models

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

let preprocess_lobster_csv ~message_csv ~orderbook_csv ~output_bin =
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

  let oc = open_out_bin output_bin in
  output_string oc "TVMS\x01";
  
  (* Default epoch timestamp for midnight *)
  let epoch_sec = 1735776000L in (* 2025-01-02 00:00:00 UTC *)
  write_int64_le oc epoch_sec;

  write_uint32_le oc (List.length asks);
  List.iter (fun ask ->
    write_int64_le oc ask.id;
    write_int64_le oc ask.size;
    write_int64_le oc ask.price
  ) asks;

  write_uint32_le oc (List.length bids);
  List.iter (fun bid ->
    write_int64_le oc bid.id;
    write_int64_le oc bid.size;
    write_int64_le oc bid.price
  ) bids;

  Printf.printf "Streaming market messages from %s into dense binary format...\n" message_csv;
  let msg_ic = open_in message_csv in
  let msg_count = ref 0 in
  (try
    while true do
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

            write_uint8 oc ev_type_int;
            write_int8 oc dir_int;
            write_int64_le oc time_ns;
            write_int64_le oc id;
            write_int64_le oc size;
            write_int64_le oc price;
            incr msg_count
          end
      | _ -> ()
    done
  with End_of_file -> close_in msg_ic);

  close_out oc;
  Printf.printf "Native OCaml Preprocessing Complete! Written %d messages to %s.\n" !msg_count output_bin
