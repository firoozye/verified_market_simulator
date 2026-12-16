(* Split the tree-queue lifecycle cost: Coq FMapAVL id_to_seq vs stdlib Map vs tree operations; poly vs int max. *)
module Q = Size_augmented_queue
module CM = Size_augmented_queue.OrderMap
module SM = Map.Make(Int)
let n = 1_700_000
let measure name f =
  Gc.full_major ();
  let w0 = Gc.minor_words () and c0 = Sys.time () in
  f ();
  let c1 = Sys.time () and w1 = Gc.minor_words () in
  Printf.printf "%-52s %6.1f ns/op  %6.1f words/op\n%!" name (1e9 *. (c1 -. c0) /. float n) ((w1 -. w0) /. float n)
let () =
  let qlen = 128 in
  let cm = ref CM.empty in for i = 0 to qlen - 1 do cm := CM.add i i !cm done;
  measure "id_to_seq as extracted Coq FMapAVL: add+find+remove" (fun () ->
    for i = qlen to qlen + n - 1 do cm := CM.add i i !cm; ignore (CM.find (i - qlen) !cm); cm := CM.remove (i - qlen) !cm done);
  let sm = ref SM.empty in for i = 0 to qlen - 1 do sm := SM.add i i !sm done;
  measure "id_to_seq as stdlib Map.Make(Int): add+find+remove" (fun () ->
    for i = qlen to qlen + n - 1 do sm := SM.add i i !sm; ignore (SM.find_opt (i - qlen) !sm); sm := SM.remove (i - qlen) !sm done);
  let t = ref Q.Leaf0 in for i = 0 to qlen - 1 do t := Q.insert_tree !t i i 100 done;
  measure "tree only: insert_tree + get_position + delete_tree" (fun () ->
    for i = qlen to qlen + n - 1 do
      t := Q.insert_tree !t i i 100; ignore (Q.get_position_tree !t (i - qlen)); t := Q.delete_tree !t (i - qlen) done);
  measure "Stdlib.max (polymorphic) x 20" (fun () -> let s = ref 0 in for i = 0 to n - 1 do for j = 0 to 19 do s := !s + max i j done done; ignore (Sys.opaque_identity !s));
  measure "Int.max (specialised) x 20" (fun () -> let s = ref 0 in for i = 0 to n - 1 do for j = 0 to 19 do s := !s + Int.max i j done done; ignore (Sys.opaque_identity !s))
