(* Cost of one order lifecycle (submit + full delete) split by data structure, at AAPL-like sizes. *)
module OM = Models.OrderMap
module PM = Models.PriceMap
module Q = Size_augmented_queue
let n = 1_700_000
let measure name f =
  Gc.full_major ();
  let w0 = Gc.minor_words () and c0 = Sys.time () in
  f ();
  let c1 = Sys.time () and w1 = Gc.minor_words () in
  Printf.printf "%-46s %6.3f s  %6.1f ns/op  %6.1f words/op\n%!" name (c1 -. c0) (1e9 *. (c1 -. c0) /. float n) ((w1 -. w0) /. float n)
let () =
  Random.init 1;
  let mk_order id = ({ Models.id = id; size = 100; price = 1000 } : Models.order) in
  (* 1. global orders map, ~98k live orders: add new, find, remove old *)
  let live = 98_000 in
  let m = ref OM.empty in
  for i = 0 to live - 1 do m := OM.add i (mk_order i) !m done;
  measure "orders map (98k): add + find + remove" (fun () ->
    for i = live to live + n - 1 do
      m := OM.add i (mk_order i) !m;
      ignore (OM.find_opt (i - live + 1) !m);
      m := OM.remove (i - live) !m
    done);
  (* 2. price map, ~550 levels: find + add (submit), find + add (delete) *)
  let lv = ref PM.empty in
  for p = 0 to 549 do lv := PM.add p (p, p) !lv done;
  measure "price map (550): 2x (find + add)" (fun () ->
    for i = 0 to n - 1 do
      let p = Random.int 550 in
      (match PM.find_opt p !lv with Some (a, b) -> lv := PM.add p (a + 1, b) !lv | None -> ());
      (match PM.find_opt p !lv with Some (a, b) -> lv := PM.add p (a - 1, b) !lv | None -> ())
    done);
  (* 3. per-level tree queue, ~128 orders: enqueue new, cancel (full) oldest *)
  let qlen = 128 in
  let q = ref Q.empty0 in
  for i = 0 to qlen - 1 do q := Q.enqueue i 100 !q done;
  measure "tree queue (128): enqueue + full cancel" (fun () ->
    for i = qlen to qlen + n - 1 do
      q := Q.enqueue i 100 !q;
      let ((q', _), _) = Q.cancel (i - qlen) 100 true !q in q := q'
    done);
  (* 4. the same queue as a list: cons on submit, splice-with-shift on delete (spec semantics) *)
  let l = ref (List.init qlen (fun i -> (qlen - 1 - i, i * 100))) in
  measure "list queue (128): cons + remove-with-shift" (fun () ->
    for i = qlen to qlen + n - 1 do
      l := (i, 0) :: !l;
      let target = i - qlen in
      let rec go acc = function
        | [] -> List.rev acc
        | (o, p) :: r when o = target -> List.rev_append acc (List.map (fun (o, p) -> (o, p - 100)) r) |> fun x -> ignore p; x
        | x :: r -> go (x :: acc) r in
      l := go [] (List.rev !l) |> List.rev
    done);
  (* 5. hand-written style: cons on submit, splice WITHOUT shifting positions *)
  let l2 = ref (List.init qlen (fun i -> (qlen - 1 - i, i * 100))) in
  measure "list queue (128): cons + remove, no shift (buggy)" (fun () ->
    for i = qlen to qlen + n - 1 do
      l2 := (i, 0) :: !l2;
      let target = i - qlen in
      l2 := List.filter (fun (o, _) -> o <> target) !l2
    done)
