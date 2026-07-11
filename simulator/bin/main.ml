let scratch_buf = Bytes.create 8

let read_int64_le buf offset =
  for i = 0 to 7 do
    Bytes.set scratch_buf i buf.{offset + i}
  done;
  Bytes.get_int64_le scratch_buf 0

let read_uint64_le buf offset =
  (* In OCaml, int64 is signed, but it will hold the 64 bits perfectly *)
  read_int64_le buf offset

let read_uint32_le buf offset =
  for i = 0 to 3 do
    Bytes.set scratch_buf i buf.{offset + i}
  done;
  Bytes.get_int32_le scratch_buf 0 |> Int32.to_int

let read_uint8 buf offset =
  Char.code buf.{offset}

let read_int8 buf offset =
  let b = Char.code buf.{offset} in
  if b > 127 then b - 256 else b

let process_file path =
  Printf.printf "Memory mapping file: %s\n" path;
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let stats = Unix.fstat fd in
  let size = stats.Unix.st_size in
  let mapping = Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|] in
  let buf = Bigarray.array1_of_genarray mapping in
  
  let magic = String.init 4 (fun i -> buf.{i}) in
  if magic <> "TVMS" then failwith "Invalid magic bytes";
  
  let version = read_uint8 buf 4 in
  let epoch = read_uint64_le buf 5 in
  Printf.printf "Header OK! Version: %d, Midnight Epoch: %Ld\n" version epoch;
  
  let offset = ref 13 in
  
  let num_asks = read_uint32_le buf !offset in
  offset := !offset + 4;
  Printf.printf "Initial Asks: %d\n" num_asks;
  offset := !offset + (num_asks * 24);
  
  let num_bids = read_uint32_le buf !offset in
  offset := !offset + 4;
  Printf.printf "Initial Bids: %d\n" num_bids;
  offset := !offset + (num_bids * 24);
  
  Printf.printf "Streaming messages...\n";
  let count = ref 0 in
  
  while !offset + 34 <= size do
    let cur = !offset in
    let event_type = read_uint8 buf cur in
    let direction = read_int8 buf (cur + 1) in
    let time_ns = read_uint64_le buf (cur + 2) in
    let id = read_uint64_le buf (cur + 10) in
    let sz = read_uint64_le buf (cur + 18) in
    let price = read_int64_le buf (cur + 26) in
    
    if !count < 5 then begin
      Printf.printf "Msg %d: Event=%d Dir=%d Time=%Ld ID=%Ld Size=%Ld Price=%Ld\n"
        !count event_type direction time_ns id sz price
    end else if !count = 5 then begin
      Printf.printf "... (suppressing further message prints) ...\n"
    end;
    
    offset := cur + 34;
    count := !count + 1
  done;
  
  Printf.printf "Successfully parsed %d messages. EOF reached.\n" !count;
  Unix.close fd

let () =
  if Array.length Sys.argv < 2 then
    Printf.printf "Usage: %s <tvms_dense_bin>\n" Sys.argv.(0)
  else
    process_file Sys.argv.(1)
