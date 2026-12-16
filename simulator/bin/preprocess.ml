open Simulator_lib

let () =
  let argv = Sys.argv in
  let n = Array.length argv in
  if n < 4 then begin
    Printf.printf
      "Usage: %s <message_csv> <orderbook_csv> <output_bin> [-canonical-out <jsonl_path>] [-canonical-limit <n>] [-symbol <ticker>]\n"
      argv.(0);
    exit 1
  end;
  let message_csv = argv.(1) in
  let orderbook_csv = argv.(2) in
  let output_bin = argv.(3) in
  let canonical_jsonl_out = ref None in
  let canonical_limit = ref None in
  let symbol = ref None in
  let i = ref 4 in
  while !i < n do
    match argv.(!i) with
    | "-canonical-out" when !i + 1 < n ->
        canonical_jsonl_out := Some argv.(!i + 1);
        i := !i + 2
    | "-canonical-limit" when !i + 1 < n ->
        canonical_limit := Some (int_of_string argv.(!i + 1));
        i := !i + 2
    | "-symbol" when !i + 1 < n ->
        symbol := Some argv.(!i + 1);
        i := !i + 2
    | flag ->
        Printf.eprintf "Unknown or incomplete option: %s\n" flag;
        exit 1
  done;
  Preprocessor.preprocess_lobster_csv
    ?symbol:!symbol
    ?canonical_jsonl_out:!canonical_jsonl_out
    ?canonical_limit:!canonical_limit
    ~message_csv
    ~orderbook_csv
    ~output_bin
    ()
