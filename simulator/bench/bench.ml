(* Stage benchmark: decode / kernel (tree) / kernel (list) / execution book / mid-price.
   Usage: bench.exe <file.bin> [repetitions] [ref] *)
open Models
open Simulator_lib

let get64 buf off =
  let b = Bytes.create 8 in
  for i = 0 to 7 do Bytes.set b i buf.{off + i} done;
  Int64.to_int (Bytes.get_int64_le b 0)
let get32 buf off =
  let b = Bytes.create 4 in
  for i = 0 to 3 do Bytes.set b i buf.{off + i} done;
  Int32.to_int (Bytes.get_int32_le b 0)
let u8 buf off = Char.code buf.{off}
let i8 buf off = let b = Char.code buf.{off} in if b > 127 then b - 256 else b

let measure name n f =
  Gc.full_major ();
  let w0 = Gc.minor_words () and t0 = Unix.gettimeofday () and c0 = Sys.time () in
  let r = f () in
  let c1 = Sys.time () and t1 = Unix.gettimeofday () and w1 = Gc.minor_words () in
  Printf.printf "%-34s cpu %6.3fs  wall %6.3fs  %8.0f msg/s  %6.1f words/msg\n%!"
    name (c1 -. c0) (t1 -. t0) (float n /. (c1 -. c0)) ((w1 -. w0) /. float n);
  r

let () =
  let path = Sys.argv.(1) in
  let reps = if Array.length Sys.argv > 2 then int_of_string Sys.argv.(2) else 3 in
  let with_reference = Array.length Sys.argv > 3 && Sys.argv.(3) = "ref" in
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let off = ref 13 in
  let read_init n dir =
    let acc = ref [] in
    let na = get32 buf !off in off := !off + 4;
    ignore n;
    for _ = 1 to na do
      let id = get64 buf !off and sz = get64 buf (!off + 8) and price = get64 buf (!off + 16) in
      acc := { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } :: !acc;
      off := !off + 24
    done; List.rev !acc in
  let init = read_init () Sell @ read_init () Buy in
  let start = !off in
  let n = (size - start) / 34 in
  let decode () =
    Array.init n (fun k ->
      let c = start + k * 34 in
      { event_type = event_type_of_int (u8 buf c); direction = side_of_int (i8 buf (c + 1));
        time_ns = get64 buf (c + 2);
        order = { id = get64 buf (c + 10); size = get64 buf (c + 18); price = get64 buf (c + 26) } }) in
  Printf.printf "file %s: %d messages (+%d initial orders)\n%!" path n (List.length init);
  let msgs = ref [||] in
  for r = 1 to reps do
    Printf.printf "--- repetition %d\n" r;
    msgs := measure "decode (Bigarray -> records)" n decode;
    let m = !msgs in
    let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
    let _ = measure "kernel: extracted, TREE queue (unguarded)" n (fun () ->
      Array.fold_left (fun b msg -> fst (Market_book.process_message_raw b msg)) b0 m) in
    let _ = measure "kernel: extracted, TREE queue (guarded/safe)" n (fun () ->
      Array.fold_left (fun b msg -> fst (Market_book.process_message b msg)) b0 m) in
    let l0 = List.fold_left Market_book_list.process_initial_order Market_book_list.empty0 init in
    let _ = measure "kernel: extracted, LIST queue" n (fun () ->
      Array.fold_left (fun b msg -> fst (Market_book_list.process_message b msg)) l0 m) in
    (* Independent hand-written engine (lists throughout), as used by the differential test.
       Opt-in with a third argument "ref": it is tens of times slower on deep books. *)
    if with_reference then begin
    let r0 = List.fold_left Reference_engine.process_message Reference_engine.empty init in
    let rfinal = measure "kernel: hand-written reference" n (fun () ->
      Array.fold_left Reference_engine.process_message r0 m) in
    if r = 1 then begin
      let tfinal = Array.fold_left (fun b msg -> fst (Market_book.process_message b msg)) b0 m in
      let levels side =
        let acc = Market_book.fold_levels tfinal side (fun p v _ a -> (p, v) :: a) [] in
        match side with Models.Buy -> acc | Models.Sell -> List.rev acc
      in
      let rlevels ls = List.map (fun (l : Reference_engine.ref_price_level) -> (l.price, l.total_volume)) ls in
      let same = rlevels rfinal.bids = levels Models.Buy
                 && rlevels rfinal.asks = levels Models.Sell in
      Printf.printf "reference and extracted final books agree on every level and volume: %b (orders %d vs %d)\n%!"
        same (Reference_engine.order_count rfinal) (Market_book.order_count tfinal)
    end
    end;
    let e0 = { Execution_book.empty with market_book = b0 } in
    let _ = measure "execution book (kernel + ghosts)" n (fun () ->
      Array.fold_left (fun e msg -> fst (Execution_book.process_new_market_message e msg)) e0 m) in
    let final = Array.fold_left (fun b msg -> fst (Market_book.process_message b msg)) b0 m in
    let _ = measure "mid-price lookup only (x n)" n (fun () ->
      let s = ref 0 in
      for _ = 1 to n do
        let pa = Market_book.best_ask final in
        if pa > 0 then s := !s + pa;
        let pb = Market_book.best_bid final in
        if pb > 0 then s := !s + pb
      done; !s) in
    ()
  done
