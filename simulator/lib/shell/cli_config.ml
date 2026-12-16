type t = {
  data_path : string;
  verify_path : string option;
  strategy_cmd : string option;
  stride_index : int option;
  stride_count : int option;
  warmup_seconds : int;
  stride_out : string option;
  latency_us : int;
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
  let latency_us = ref 5 in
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
    audit_valid_messages = !audit_valid_messages;
    commit_hash = !commit_hash;
    dataset_hash = !dataset_hash;
    compute_hash = !compute_hash;
  }
