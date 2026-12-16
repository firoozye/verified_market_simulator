open Models

type buffer = (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t

type header = {
  version : int;
  epoch_sec : int;
  num_asks : int;
  num_bids : int;
  initial_offset : int;
  num_messages : int;
}

let magic = "TVMS"
let fixed_header_size = 13
let ask_bid_record_size = 24
let message_size = 34

let get_u8 (buf : buffer) off =
  Char.code (Bigarray.Array1.unsafe_get buf off)

let get_i8 (buf : buffer) off =
  let b = Char.code (Bigarray.Array1.unsafe_get buf off) in
  if b > 127 then b - 256 else b

let get_u32 (buf : buffer) off =
  (get_u8 buf off) lor
  ((get_u8 buf (off + 1)) lsl 8) lor
  ((get_u8 buf (off + 2)) lsl 16) lor
  ((get_u8 buf (off + 3)) lsl 24)

let get_i64 (buf : buffer) off =
  let b7 = get_u8 buf (off + 7) in
  let hi = b7 land 0xC0 in
  if hi <> 0 && hi <> 0xC0 then failwith "TVMS value overflowed OCaml 63-bit native int";
  let b0 = get_u8 buf off in
  let b1 = get_u8 buf (off + 1) in
  let b2 = get_u8 buf (off + 2) in
  let b3 = get_u8 buf (off + 3) in
  let b4 = get_u8 buf (off + 4) in
  let b5 = get_u8 buf (off + 5) in
  let b6 = get_u8 buf (off + 6) in
  let b7_s = if b7 > 127 then b7 - 256 else b7 in
  b0 lor (b1 lsl 8) lor (b2 lsl 16) lor (b3 lsl 24) lor
  (b4 lsl 32) lor (b5 lsl 40) lor (b6 lsl 48) lor (b7_s lsl 56)

let mmap_file path =
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  (fd, size, buf)

let close_mmap fd =
  Unix.close fd

let read_header (buf : buffer) file_size =
  if file_size < fixed_header_size then
    failwith "TVMS file truncated: smaller than fixed header size (13 bytes)";
  let m0 = Char.escaped (Bigarray.Array1.unsafe_get buf 0) in
  let m1 = Char.escaped (Bigarray.Array1.unsafe_get buf 1) in
  let m2 = Char.escaped (Bigarray.Array1.unsafe_get buf 2) in
  let m3 = Char.escaped (Bigarray.Array1.unsafe_get buf 3) in
  let read_magic = m0 ^ m1 ^ m2 ^ m3 in
  if read_magic <> magic then
    failwith (Printf.sprintf "Invalid TVMS magic bytes: expected %s, got %s" magic read_magic);
  let version = get_u8 buf 4 in
  let epoch_sec = get_i64 buf 5 in
  let off = ref fixed_header_size in
  if file_size < !off + 4 then
    failwith "TVMS file truncated before asks count";
  let num_asks = get_u32 buf !off in
  off := !off + 4 + (num_asks * ask_bid_record_size);
  if file_size < !off + 4 then
    failwith "TVMS file truncated before bids count";
  let num_bids = get_u32 buf !off in
  off := !off + 4 + (num_bids * ask_bid_record_size);
  if file_size < !off then
    failwith "TVMS file truncated before message stream";
  let initial_offset = !off in
  let num_messages = (file_size - initial_offset) / message_size in
  { version; epoch_sec; num_asks; num_bids; initial_offset; num_messages }

let read_initial_orders (buf : buffer) (hdr : header) =
  let off = ref fixed_header_size in
  let read_records count dir =
    let na = get_u32 buf !off in
    off := !off + 4;
    assert (na = count);
    let acc = ref [] in
    for _ = 1 to count do
      let id = get_i64 buf !off in
      let sz = get_i64 buf (!off + 8) in
      let price = get_i64 buf (!off + 16) in
      acc := { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } :: !acc;
      off := !off + ask_bid_record_size
    done;
    List.rev !acc
  in
  let asks = read_records hdr.num_asks Sell in
  let bids = read_records hdr.num_bids Buy in
  asks @ bids

let read_initial_order_lists (buf : buffer) (hdr : header) : Models.order list * Models.order list =
  let off = ref fixed_header_size in
  let read_records count =
    let na = get_u32 buf !off in
    off := !off + 4;
    assert (na = count);
    let acc = ref [] in
    for _ = 1 to count do
      let id = get_i64 buf !off in
      let sz = get_i64 buf (!off + 8) in
      let price = get_i64 buf (!off + 16) in
      acc := ({ id; size = sz; price } : Models.order) :: !acc;
      off := !off + ask_bid_record_size
    done;
    List.rev !acc
  in
  let asks = read_records hdr.num_asks in
  let bids = read_records hdr.num_bids in
  (asks, bids)

let read_message_at (buf : buffer) off =
  let ev = event_type_of_int (get_u8 buf off) in
  let dir = side_of_int (get_i8 buf (off + 1)) in
  let time_ns = get_i64 buf (off + 2) in
  let id = get_i64 buf (off + 10) in
  let size = get_i64 buf (off + 18) in
  let price = get_i64 buf (off + 26) in
  { event_type = ev; direction = dir; time_ns; order = { id; size; price } }

let get_message_time_ns (buf : buffer) off =
  get_i64 buf (off + 2)

let iter_messages ?(start_idx=0) ?end_idx (buf : buffer) (hdr : header) f =
  let last_idx = match end_idx with
    | None -> hdr.num_messages
    | Some e -> min e hdr.num_messages
  in
  for k = start_idx to last_idx - 1 do
    let off = hdr.initial_offset + (k * message_size) in
    f (read_message_at buf off)
  done

let decode_dataset path =
  let fd, size, buf = mmap_file path in
  let hdr = read_header buf size in
  let init = read_initial_orders buf hdr in
  let n = hdr.num_messages in
  let t0 = Unix.gettimeofday () and c0 = Sys.time () in
  let msgs = Array.init n (fun k ->
    let c = hdr.initial_offset + (k * message_size) in
    read_message_at buf c
  ) in
  let c1 = Sys.time () and t1 = Unix.gettimeofday () in
  close_mmap fd;
  (init, msgs, n, c1 -. c0, t1 -. t0)
