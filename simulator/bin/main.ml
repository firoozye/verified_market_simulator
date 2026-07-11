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

open Simulator_lib.Models
open Simulator_lib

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
  
  let rec read_initial_orders acc count dir offset =
    if count = 0 then (acc, offset)
    else
      let id = read_uint64_le buf offset in
      let sz = read_uint64_le buf (offset + 8) in
      let price = read_int64_le buf (offset + 16) in
      let msg = { event_type = Submit; direction = dir; time_ns = 0L; order = { id; size = sz; price } } in
      let (new_acc, _) = Market_book.process_message acc msg in
      read_initial_orders new_acc (count - 1) dir (offset + 24)
  in
  
  let (book_with_asks, new_offset) = read_initial_orders Market_book.empty num_asks Sell !offset in
  offset := new_offset;
  
  let num_bids = read_uint32_le buf !offset in
  offset := !offset + 4;
  Printf.printf "Initial Bids: %d\n" num_bids;
  
  let (book_with_bids, new_offset) = read_initial_orders book_with_asks num_bids Buy !offset in
  offset := new_offset;
  
  Printf.printf "Streaming messages into pure functional matching engine...\n";
  let count = ref 0 in
  let current_book = ref book_with_bids in
  
  let out_ch = open_out "data/ocaml_test_book.csv" in
  while !offset + 34 <= size do
    let cur = !offset in
    let ev_type_int = read_uint8 buf cur in
    let dir_int = read_int8 buf (cur + 1) in
    let time_ns = read_uint64_le buf (cur + 2) in
    let id = read_uint64_le buf (cur + 10) in
    let sz = read_uint64_le buf (cur + 18) in
    let price = read_int64_le buf (cur + 26) in
    
    let msg = {
      event_type = event_type_of_int ev_type_int;
      direction = side_of_int dir_int;
      time_ns;
      order = { id; size = sz; price }
    } in
    
    let (next_book, _) = Market_book.process_message !current_book msg in
    current_book := next_book;
    
    if !count = 1000000 then begin
      let csv_line = Market_book.to_lobster_csv !current_book 10 in
      Printf.fprintf out_ch "%s\n" csv_line
    end;
    if !count mod 100000 = 0 then Printf.printf "Processed %d messages\n%!" !count;
    
    offset := cur + 34;
    count := !count + 1
  done;
  close_out out_ch;
  
  Printf.printf "Successfully matched %d messages completely functionally! EOF reached.\n" !count;
  let total_orders = Market_book.OrderMap.cardinal !current_book.orders in
  Printf.printf "Final Open Orders in Book: %d\n" total_orders;
  
  Unix.close fd

let () =
  if Array.length Sys.argv < 2 then
    Printf.printf "Usage: %s <tvms_dense_bin>\n" Sys.argv.(0)
  else
    process_file Sys.argv.(1)
