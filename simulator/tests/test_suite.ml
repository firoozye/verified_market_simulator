open Simulator_lib.Backtest_utils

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

let () =
  Printf.printf "Running OCaml Backtesting Orchestrator Unit Tests...\n";
  test_stride_bounds ();
  test_pack_state_bin ();
  test_pack_fill_bin ();
  Printf.printf "All OCaml Orchestrator Unit Tests PASSED!\n"
