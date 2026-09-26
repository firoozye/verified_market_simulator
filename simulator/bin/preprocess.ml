open Simulator_lib

let () =
  let argv = Sys.argv in
  if Array.length argv < 4 then begin
    Printf.printf "Usage: %s <message_csv> <orderbook_csv> <output_bin>\n" argv.(0);
    exit 1
  end;
  let message_csv = argv.(1) in
  let orderbook_csv = argv.(2) in
  let output_bin = argv.(3) in
  Preprocessor.preprocess_lobster_csv ~message_csv ~orderbook_csv ~output_bin
