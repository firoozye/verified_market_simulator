(* main.exe's exact decode path, streaming, no kernel; vs a direct Bigarray reader. *)
open Models
let scratch_buf = Bytes.create 8
let read_int64_le buf offset = for i = 0 to 7 do Bytes.set scratch_buf i buf.{offset + i} done; Bytes.get_int64_le scratch_buf 0
let int_of_int64_safe (v : int64) = let lo = Int64.of_int min_int and hi = Int64.of_int max_int in if v < lo || v > hi then failwith "ovf" else Int64.to_int v
let read_int_direct (buf : (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t) off =
  (* little-endian 63-bit read without boxing *)
  let r = ref 0 in for i = 7 downto 0 do r := (!r lsl 8) lor Char.code (Bigarray.Array1.unsafe_get buf (off + i)) done; !r
let () =
  let fd = Unix.openfile Sys.argv.(1) [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let n = (size - 21) / 34 in
  let run name f = Gc.full_major (); let w0 = Gc.minor_words () and c0 = Sys.time () in let s = f () in
    let c1 = Sys.time () and w1 = Gc.minor_words () in
    Printf.printf "%-40s %6.3f s  %6.1f ns/msg  %5.1f words/msg (chk %d)\n%!" name (c1 -. c0) (1e9 *. (c1 -. c0) /. float n) ((w1 -. w0) /. float n) s in
  run "main.exe decode (scratch Bytes + Int64)" (fun () ->
    let acc = ref 0 in
    for k = 0 to n - 1 do let c = 21 + k * 34 in
      let msg = { event_type = event_type_of_int (Char.code buf.{c}); direction = side_of_int (Char.code buf.{c+1});
        time_ns = read_int64_le buf (c + 2) |> int_of_int64_safe;
        order = { id = read_int64_le buf (c + 10) |> int_of_int64_safe; size = read_int64_le buf (c + 18) |> int_of_int64_safe;
                  price = read_int64_le buf (c + 26) |> int_of_int64_safe } } in
      acc := !acc + (Sys.opaque_identity msg).order.size done; !acc);
  let bbuf = Obj.magic buf in
  run "direct unboxed Bigarray reads" (fun () ->
    let acc = ref 0 in
    for k = 0 to n - 1 do let c = 21 + k * 34 in
      let msg = { event_type = event_type_of_int (Char.code buf.{c}); direction = side_of_int (Char.code buf.{c+1});
        time_ns = read_int_direct bbuf (c + 2);
        order = { id = read_int_direct bbuf (c + 10); size = read_int_direct bbuf (c + 18); price = read_int_direct bbuf (c + 26) } } in
      acc := !acc + (Sys.opaque_identity msg).order.size done; !acc);
  run "Tvms.read_message_at (unified codec)" (fun () ->
    let acc = ref 0 in
    for k = 0 to n - 1 do let c = 21 + k * 34 in
      let msg = Simulator_lib.Tvms.read_message_at buf c in
      acc := !acc + (Sys.opaque_identity msg).order.size done; !acc)

