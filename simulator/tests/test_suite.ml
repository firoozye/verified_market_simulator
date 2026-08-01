open Simulator_lib.Backtest_utils
open Simulator_lib.Size_augmented_queue

let test_stride_bounds () =
  let w_t, s_t, e_t = calculate_stride_bounds 10_000 110_000 2 5 10 in
  assert (s_t = 30000);
  assert (e_t = 50000);
  assert (w_t = 30000 - (10 * 1_000_000_000));
  Printf.printf "test_stride_bounds passed!\n"

let test_pack_state_bin () =
  let buf = pack_state_bin 1 (-1) 987654321 123 456 789 1000 2000 3000 4000 500 600 in
  assert (Bytes.length buf = 82);
  assert (Bytes.get_uint8 buf 0 = 1);
  assert (Bytes.get_int8 buf 1 = -1);
  assert (Bytes.get_int64_le buf 2 = 987654321L);
  assert (Bytes.get_int64_le buf 10 = 123L);
  assert (Bytes.get_int64_le buf 18 = 456L);
  assert (Bytes.get_int64_le buf 26 = 789L);
  assert (Bytes.get_int64_le buf 34 = 1000L);
  assert (Bytes.get_int64_le buf 42 = 2000L);
  assert (Bytes.get_int64_le buf 50 = 3000L);
  assert (Bytes.get_int64_le buf 58 = 4000L);
  assert (Bytes.get_int64_le buf 66 = 500L);
  assert (Bytes.get_int64_le buf 74 = 600L);
  Printf.printf "test_pack_state_bin passed!\n"

let test_pack_fill_bin () =
  let buf = pack_fill_bin true 999 150 10000 in
  assert (Bytes.length buf = 25);
  assert (Bytes.get_uint8 buf 0 = 1);
  assert (Bytes.get_int64_le buf 1 = 999L);
  assert (Bytes.get_int64_le buf 9 = 150L);
  assert (Bytes.get_int64_le buf 17 = 10000L);
  Printf.printf "test_pack_fill_bin passed!\n"

let test_size_augmented_queue () =
  Random.init 42;
  let q_tree = ref empty in
  let q_ref = ref [] in
  let active_ids = ref [] in
  
  for step = 1 to 20_000 do
    let action = Random.int 3 in
    if action = 0 || !active_ids = [] then (
      (* Enqueue *)
      let oid = Random.int 100_000_000 in
      let sz = 1 + Random.int 100 in
      if not (List.mem oid !active_ids) then (
        q_tree := enqueue oid sz !q_tree;
        q_ref := !q_ref @ [(oid, sz)];
        active_ids := oid :: !active_ids
      )
    ) else if action = 1 then (
      (* Cancel *)
      let idx = Random.int (List.length !active_ids) in
      let oid = List.nth !active_ids idx in
      let rec get_sz = function
        | [] -> 0
        | (id, sz) :: _ when id = oid -> sz
        | _ :: rest -> get_sz rest
      in
      let current_sz = get_sz !q_ref in
      if current_sz > 0 then (
        let is_full = Random.bool () || current_sz = 1 in
        let remove_qty = if is_full then current_sz else 1 + Random.int current_sz in
        
        let (tree_next, tree_delta, tree_pos) = cancel oid remove_qty is_full !q_tree in
        
        let rec ref_cancel_helper acc_list acc_sz = function
          | [] -> (!q_ref, 0, 0)
          | (id, sz) :: rest ->
              if id = oid then
                let delta = -remove_qty in
                if is_full then
                  (acc_list @ rest, delta, acc_sz)
                else
                  (acc_list @ [(id, sz - remove_qty)] @ rest, delta, acc_sz)
              else
                ref_cancel_helper (acc_list @ [(id, sz)]) (acc_sz + sz) rest
        in
        let (ref_next, ref_delta, ref_pos) = ref_cancel_helper [] 0 !q_ref in
        
        assert (tree_delta = ref_delta);
        assert (tree_pos = ref_pos);
        
        q_tree := tree_next;
        q_ref := ref_next;
        if is_full then
          active_ids := List.filter (fun id -> id <> oid) !active_ids
      )
    ) else (
      (* Get Position / Query *)
      let oid = if Random.bool () && !active_ids <> [] then
                  List.nth !active_ids (Random.int (List.length !active_ids))
                else
                  Random.int 100_000_000
      in
      let tree_pos = get_position oid !q_tree in
      
      let rec ref_pos_helper acc = function
        | [] -> 0
        | (id, sz) :: rest ->
            if id = oid then acc
            else ref_pos_helper (acc + sz) rest
      in
      let rec exists = function
        | [] -> false
        | (id, _) :: rest -> id = oid || exists rest
      in
      let ref_pos = if exists !q_ref then ref_pos_helper 0 !q_ref else 0 in
      
      assert (tree_pos = ref_pos)
    )
  done;
  Printf.printf "test_size_augmented_queue passed!\n"

let () =
  Printf.printf "Running OCaml Backtesting Orchestrator Unit Tests...\n";
  test_stride_bounds ();
  test_pack_state_bin ();
  test_pack_fill_bin ();
  test_size_augmented_queue ();
  Printf.printf "All OCaml Orchestrator Unit Tests PASSED!\n"
