type t = {
  data_path : string;
  verify_path : string option;
  strategy_cmd : string option;
  stride_index : int option;
  stride_count : int option;
  warmup_seconds : int;
  stride_out : string option;
  latency_us : int;
  feed_view : Latency_scheduler.feed_view;
  feed_latency_us : int;
  feed_latency_model : Latency_scheduler.latency_model option;
  order_latency_model : Latency_scheduler.latency_model option;
  wakeup_us : int;
  seed : int;
  audit_log : string option;
  audit_valid_messages : bool;
  commit_hash : string option;
  dataset_hash : string option;
  compute_hash : bool;
}

let parse ?(argv = Sys.argv) () =
  let argc = Array.length argv in
  if argc < 2 then begin
    Printf.eprintf "Usage: %s <tvms_dense_bin> [-verify <verification.bin>] [-strategy <cmd>] [-audit-valid-messages]\n" argv.(0);
    exit 1
  end;
  let data_path = ref "" in
  let verify_path = ref None in
  let strategy_cmd = ref None in
  let stride_index = ref None in
  let stride_count = ref None in
  let warmup_seconds = ref 3600 in
  let stride_out = ref None in
  let parse_feed_view s =
    let low = String.lowercase_ascii s in
    if low = "l3" then Latency_scheduler.L3
    else if low = "l2" || low = "event_l2" then Latency_scheduler.EventL2
    else if String.starts_with ~prefix:"conflated:" low then
      let ms = int_of_string (String.sub low 10 (String.length low - 10)) in
      Latency_scheduler.ConflatedL2 (ms * 1_000_000)
    else if String.starts_with ~prefix:"topn:" low then
      let n = int_of_string (String.sub low 5 (String.length low - 5)) in
      Latency_scheduler.TopNL2 n
    else failwith ("Unknown -feed-view: " ^ s)
  in
  let parse_lat_dist s =
    let parts = String.split_on_char ':' (String.lowercase_ascii s) in
    match parts with
    | [ "det"; us ] -> Latency_scheduler.Deterministic (int_of_string us * 1000)
    | [ "unif"; lo; hi ] ->
        Latency_scheduler.Uniform { min_ns = int_of_string lo * 1000; max_ns = int_of_string hi * 1000 }
    | [ "exp"; mean ] ->
        Latency_scheduler.Exponential { mean_ns = float_of_string mean *. 1000.0 }
    | _ -> failwith ("Unknown latency dist: " ^ s)
  in
  let latency_us = ref 5 in
  let feed_view = ref Latency_scheduler.L3 in
  let feed_latency_us = ref 0 in
  let feed_latency_model = ref None in
  let order_latency_model = ref None in
  let wakeup_us = ref 1_000_000 in
  let seed = ref 0 in
  let audit_log = ref None in
  let audit_valid_messages = ref false in
  let commit_hash = ref None in
  let dataset_hash = ref None in
  let compute_hash = ref false in

  let i = ref 1 in
  while !i < argc do
    let arg = argv.(!i) in
    if arg = "-verify" && !i + 1 < argc then (
      verify_path := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-strategy" && !i + 1 < argc then (
      strategy_cmd := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-stride-index" && !i + 1 < argc then (
      stride_index := Some (int_of_string argv.(!i + 1));
      i := !i + 2
    ) else if arg = "-stride-count" && !i + 1 < argc then (
      stride_count := Some (int_of_string argv.(!i + 1));
      i := !i + 2
    ) else if arg = "-warmup-seconds" && !i + 1 < argc then (
      warmup_seconds := int_of_string argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-stride-out" && !i + 1 < argc then (
      stride_out := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-audit-valid-messages" then (
      audit_valid_messages := true;
      i := !i + 1
    ) else if arg = "-latency-us" && !i + 1 < argc then (
      latency_us := int_of_string argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-feed-view" && !i + 1 < argc then (
      feed_view := parse_feed_view argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-feed-latency-us" && !i + 1 < argc then (
      feed_latency_us := int_of_string argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-feed-latency-dist" && !i + 1 < argc then (
      feed_latency_model := Some (parse_lat_dist argv.(!i + 1));
      i := !i + 2
    ) else if arg = "-order-latency-dist" && !i + 1 < argc then (
      order_latency_model := Some (parse_lat_dist argv.(!i + 1));
      i := !i + 2
    ) else if arg = "-wakeup-us" && !i + 1 < argc then (
      wakeup_us := int_of_string argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-seed" && !i + 1 < argc then (
      seed := int_of_string argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-audit-log" && !i + 1 < argc then (
      audit_log := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-commit-hash" && !i + 1 < argc then (
      commit_hash := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-dataset-hash" && !i + 1 < argc then (
      dataset_hash := Some argv.(!i + 1);
      i := !i + 2
    ) else if arg = "-compute-hash" then (
      compute_hash := true;
      i := !i + 1
    ) else if !data_path = "" && not (String.starts_with ~prefix:"-" arg) then (
      data_path := arg;
      i := !i + 1
    ) else (
      i := !i + 1
    )
  done;

  if !data_path = "" then begin
    Printf.eprintf "Usage: %s <tvms_dense_bin> [-verify <verification.bin>] [-strategy <cmd>] [-audit-valid-messages]\n" argv.(0);
    exit 1
  end;

  {
    data_path = !data_path;
    verify_path = !verify_path;
    strategy_cmd = !strategy_cmd;
    stride_index = !stride_index;
    stride_count = !stride_count;
    warmup_seconds = !warmup_seconds;
    stride_out = !stride_out;
    latency_us = !latency_us;
    feed_view = !feed_view;
    feed_latency_us = !feed_latency_us;
    feed_latency_model = !feed_latency_model;
    order_latency_model = !order_latency_model;
    wakeup_us = !wakeup_us;
    seed = !seed;
    audit_log = !audit_log;
    audit_valid_messages = !audit_valid_messages;
    commit_hash = !commit_hash;
    dataset_hash = !dataset_hash;
    compute_hash = !compute_hash;
  }
