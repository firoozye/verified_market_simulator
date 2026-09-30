open Models
open Simulator_lib
let get64 buf off = let b = Bytes.create 8 in for i = 0 to 7 do Bytes.set b i buf.{off + i} done; Int64.to_int (Bytes.get_int64_le b 0)
let () =
  let path = Sys.argv.(1) in
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let start = 13 + 4 + 4 in
  let n = (size - start) / 34 in
  let words = Array.make 9 0. and cnt = Array.make 9 0 in
  let b = ref Market_book.empty in
  for k = 0 to n - 1 do
    let c = start + k * 34 in
    let et = Char.code buf.{c} in
    let msg = { event_type = event_type_of_int et; direction = side_of_int (let x = Char.code buf.{c+1} in if x > 127 then x - 256 else x);
                time_ns = get64 buf (c + 2); order = { id = get64 buf (c + 10); size = get64 buf (c + 18); price = get64 buf (c + 26) } } in
    let w0 = Gc.minor_words () in
    b := fst (Market_book.process_message !b msg);
    let w1 = Gc.minor_words () in
    let i = if et < 9 then et else 0 in
    words.(i) <- words.(i) +. (w1 -. w0); cnt.(i) <- cnt.(i) + 1
  done;
  let names = [|"other";"1 Submit";"2 Cancel";"3 Delete";"4 ExecVisible";"5 ExecHidden";"6 Cross";"7 Halt";"8"|] in
  let tot = Array.fold_left (+.) 0. words in
  Array.iteri (fun i w -> if cnt.(i) > 0 then
    Printf.printf "%-14s %9d msgs (%5.1f%%)  %6.1f words/msg  %5.1f%% of kernel allocation\n" names.(i) cnt.(i)
      (100. *. float cnt.(i) /. float n) (w /. float cnt.(i)) (100. *. w /. tot)) words;
  let q = ref [] in
  Models.PriceMap.iter (fun _ (l : Models.price_level) -> q := Size_augmented_queue.queue_rev_list l.queue_rev |> List.length |> fun x -> x :: !q) !b.bids;
  let qs = List.sort compare !q in let m = List.length qs in
  if m > 0 then Printf.printf "final bid levels: %d, median queue length %d, p90 %d, max %d; resting orders %d\n" m (List.nth qs (m/2)) (List.nth qs (m*9/10)) (List.nth qs (m-1)) (Models.OrderMap.cardinal !b.orders)
