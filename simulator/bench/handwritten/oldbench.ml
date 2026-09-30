(* Kernel-only comparison on identical decoded messages: extracted kernel vs hand-written c7a0c76 (Int64 and int).
   Usage: oldbench.exe <file.tvms> *)
let rd buf off = let r = ref 0 in for i = 7 downto 0 do r := (!r lsl 8) lor Char.code buf.{off + i} done; !r
let measure name n f =
  Gc.full_major (); let w0 = Gc.minor_words () and c0 = Sys.time () in let r = f () in
  let c1 = Sys.time () and w1 = Gc.minor_words () in
  Printf.printf "%-44s cpu %6.3fs  %9.0f msg/s  %6.1f words/msg\n%!" name (c1 -. c0) (float n /. (c1 -. c0)) ((w1 -. w0) /. float n); r
let () =
  let fd = Unix.openfile Sys.argv.(1) [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let n = (size - 21) / 34 in
  let raw = Array.init n (fun k -> let c = 21 + k * 34 in
    (Char.code buf.{c}, (let x = Char.code buf.{c+1} in if x > 127 then x - 256 else x), rd buf (c+2), rd buf (c+10), rd buf (c+18), rd buf (c+26))) in
  let cur = Array.map (fun (e, d, t, id, sz, p) -> ({ Models.event_type = Models.event_type_of_int e; direction = Models.side_of_int d; time_ns = t; order = { id; size = sz; price = p } } : Models.message)) raw in
  let o64 = Array.map (fun (e, d, t, id, sz, p) -> ({ Old_models.event_type = Old_models.event_type_of_int e; direction = Old_models.side_of_int d; time_ns = Int64.of_int t; order = { id = Int64.of_int id; size = Int64.of_int sz; price = Int64.of_int p } } : Old_models.message)) raw in
  let oi = Array.map (fun (e, d, t, id, sz, p) -> ({ Oldi_models.event_type = Oldi_models.event_type_of_int e; direction = Oldi_models.side_of_int d; time_ns = t; order = { id; size = sz; price = p } } : Oldi_models.message)) raw in
  Printf.printf "%s: %d messages\n" Sys.argv.(1) n;
  for _ = 1 to 2 do
    let b1 = measure "current extracted kernel (main, after PR #2)" n (fun () -> Array.fold_left (fun b m -> fst (Simulator_lib.Market_book.process_message b m)) Simulator_lib.Market_book.empty cur) in
    let b2 = measure "hand-written c7a0c76 (Int64, list queue)" n (fun () -> Array.fold_left (fun b m -> fst (Old_market_book.process_message b m)) Old_market_book.empty o64) in
    let b3 = measure "hand-written c7a0c76 (int, list queue)" n (fun () -> Array.fold_left (fun b m -> fst (Oldi_market_book.process_message b m)) Oldi_market_book.empty oi) in
    let vol1 m = Models.PriceMap.fold (fun _ (l : Models.price_level) a -> a + l.total_volume) m 0 in
    let vol3 m = Oldi_market_book.PriceMap.fold (fun _ (l : Oldi_market_book.price_level) a -> a + l.total_volume) m 0 in
    Printf.printf "  same final book? orders %d/%d/%d, bid vol %d/%d, ask vol %d/%d\n"
      (Models.OrderMap.cardinal b1.orders) (Old_market_book.OrderMap.cardinal b2.Old_market_book.orders) (Oldi_market_book.OrderMap.cardinal b3.Oldi_market_book.orders)
      (vol1 b1.bids) (vol3 b3.Oldi_market_book.bids) (vol1 b1.asks) (vol3 b3.Oldi_market_book.asks)
  done
