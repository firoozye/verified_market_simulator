open Models
open Simulator_lib

let generate_python_fixture path =
  let rec find_script dir =
    let candidate = Filename.concat dir "scripts/make_test_tvms.py" in
    if Sys.file_exists candidate then candidate
    else
      let parent = Filename.dirname dir in
      if parent = dir then failwith "Could not find scripts/make_test_tvms.py"
      else find_script parent
  in
  let script_path = find_script (Sys.getcwd ()) in
  let cmd = Printf.sprintf "python3 %s %s" (Filename.quote script_path) (Filename.quote path) in
  let exit_code = Sys.command cmd in
  if exit_code <> 0 then failwith (Printf.sprintf "Python fixture generation failed with exit code %d" exit_code)

let test_cross_language_roundtrip () =
  let tmp_path = Filename.temp_file "vms_roundtrip_" ".tvms" in
  generate_python_fixture tmp_path;

  let (fd, size, buf) = Tvms.mmap_file tmp_path in
  let hdr = Tvms.read_header buf size in

  (* 1. Header validation *)
  assert (hdr.version = 1);
  assert (hdr.epoch_sec = 1767312000);
  assert (hdr.num_asks = 2);
  assert (hdr.num_bids = 2);
  assert (hdr.num_messages = 4);

  (* 2. Initial resting orders validation *)
  let initial_orders = Tvms.read_initial_orders buf hdr in
  assert (List.length initial_orders = 4);

  let ask1 = List.nth initial_orders 0 in
  assert (ask1.direction = Sell);
  assert (ask1.order.id = 101 && ask1.order.size = 150 && ask1.order.price = 15000);

  let ask2 = List.nth initial_orders 1 in
  assert (ask2.direction = Sell);
  assert (ask2.order.id = 102 && ask2.order.size = 300 && ask2.order.price = 15050);

  let bid1 = List.nth initial_orders 2 in
  assert (bid1.direction = Buy);
  assert (bid1.order.id = 201 && bid1.order.size = 200 && bid1.order.price = 14950);

  let bid2 = List.nth initial_orders 3 in
  assert (bid2.direction = Buy);
  assert (bid2.order.id = 202 && bid2.order.size = 400 && bid2.order.price = 14900);

  (* 3. Message stream validation *)
  let msgs = ref [] in
  Tvms.iter_messages buf hdr (fun m -> msgs := m :: !msgs);
  let msgs = List.rev !msgs in
  assert (List.length msgs = 4);

  let m1 = List.nth msgs 0 in
  assert (m1.event_type = Submit);
  assert (m1.direction = Buy);
  assert (m1.time_ns = 34200000000000);
  assert (m1.order.id = 301 && m1.order.size = 50 && m1.order.price = 14960);

  let m2 = List.nth msgs 1 in
  assert (m2.event_type = Cancel);
  assert (m2.direction = Sell);
  assert (m2.time_ns = 34200000050000);
  assert (m2.order.id = 101 && m2.order.size = 50 && m2.order.price = 15000);

  let m3 = List.nth msgs 2 in
  assert (m3.event_type = Delete);
  assert (m3.direction = Buy);
  assert (m3.time_ns = 34200000100000);
  assert (m3.order.id = 202 && m3.order.size = 400 && m3.order.price = 14900);

  let m4 = List.nth msgs 3 in
  assert (m4.event_type = ExecuteVisible);
  assert (m4.direction = Sell);
  assert (m4.time_ns = 34200000150000);
  assert (m4.order.id = 102 && m4.order.size = 100 && m4.order.price = 15050);

  Tvms.close_mmap fd;
  Sys.remove tmp_path;
  Printf.printf "Cross-language Python -> OCaml TVMS roundtrip test PASSED!\n"

let () =
  test_cross_language_roundtrip ()
