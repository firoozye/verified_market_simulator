open Models
open Simulator_lib

let test_canonical_schema_conformance () =
  Printf.printf "[TEST] Canonical Schema & Capability Conformance... ";
  let prov = Provenance.create_record
    ~source_file:"AAPL_2025-03-03_message_20.csv"
    ~byte_offset:1024L
    ~raw_event_code:1
    ~adapter_version:"1.0.0"
    ~transformation:Provenance.Observed
    ~reason:""
  in
  let ev = Canonical_event.create_canonical_event
    ~schema_version:"1.0.0"
    ~side:Buy
    ~event_id:1001L
    ~exchange_time_ns:1000000L
    ~receive_time_ns:1000005L
    ~symbol:"AAPL"
    ~event_type:Submit
    ~price:15000
    ~size:100
    ~order_id:(Some 555)
    ~capability:Canonical_event.L3
    ~provenance:prov
    ()
  in
  assert (ev.schema_version = "1.0.0");
  assert (ev.order_id = Some 555);
  assert (ev.side = Some Buy);
  assert (ev.provenance.transformation = Provenance.Observed);
  assert (Provenance.lineage_length ev.provenance = 1);
  assert (Provenance.root_source_of_lineage ev.provenance = "AAPL_2025-03-03_message_20.csv");
  assert (Provenance.root_offset_of_lineage ev.provenance = 1024);
  Printf.printf "PASSED\n"

let test_provenance_lineage_invariants () =
  Printf.printf "[TEST] Extracted Provenance Lineage Invariant Integrity... ";
  let valid_obs = Provenance.create_record
    ~source_file:"feed.csv"
    ~byte_offset:64L
    ~raw_event_code:1
    ~adapter_version:"1.0.0"
    ~transformation:Provenance.Observed
    ~reason:""
  in
  assert (valid_obs.transformation = Provenance.Observed);
  assert (Provenance.lineage_length valid_obs = 1);

  let appended = Provenance.append_transformation
    valid_obs
    ~transformation:Provenance.Corrected
    ~adapter_version:"1.1.0"
    ~reason:"Normalized timestamp"
  in
  assert (Provenance.lineage_length appended = 2);
  assert (Provenance.root_source_of_lineage appended = "feed.csv");
  assert (Provenance.root_offset_of_lineage appended = 64);

  let valid_inf = Provenance.create_record
    ~source_file:"feed.csv"
    ~byte_offset:100L
    ~raw_event_code:4
    ~adapter_version:"1.0.0"
    ~transformation:Provenance.Inferred
    ~reason:"Depth-10 ghost order inference"
  in
  assert (valid_inf.reason <> "");
  assert (Provenance.lineage_length valid_inf = 2);
  Printf.printf "PASSED\n"

let test_quality_vs_capability_separation () =
  Printf.printf "[TEST] Orthogonal Feed Capability vs Data Quality Grade... ";
  let clean_l3 = {
    Quality_report.empty_metrics with
    feed_capability = Canonical_event.L3;
    total_messages = 10_000L;
  } in
  assert (Quality_report.compute_quality_grade clean_l3 = Quality_report.Clean);

  let noisy_l3 = {
    clean_l3 with
    unmatched_cancels = 5;
    timestamp_anomalies = 1;
  } in
  assert (noisy_l3.feed_capability = Canonical_event.L3);
  assert (Quality_report.compute_quality_grade noisy_l3 = Quality_report.Degraded);
  let json = Quality_report.to_json_string noisy_l3 in
  assert (String.length json > 0);
  Printf.printf "PASSED\n"

let test_preprocessor_time_parsing () =
  Printf.printf "[TEST] Preprocessor Nanosecond Time Parser... ";
  let t1 = Preprocessor.parse_lobster_time_ns "34200.123456789" in
  assert (t1 = 34200123456789L);
  let t2 = Preprocessor.parse_lobster_time_ns "57600" in
  assert (t2 = 57600000000000L);
  Printf.printf "PASSED\n"

let test_lobster_preprocessor_canonical_emission () =
  Printf.printf "[TEST] LOBSTER Preprocessor End-to-End Canonical & TVMS Emission... ";
  let tmp_dir = Filename.get_temp_dir_name () in
  let msg_csv = Filename.concat tmp_dir "TESTSYM_2025-03-03_message.csv" in
  let ob_csv = Filename.concat tmp_dir "TESTSYM_2025-03-03_orderbook.csv" in
  let out_bin = Filename.concat tmp_dir "TESTSYM_2025-03-03.tvms" in
  let out_jsonl = Filename.concat tmp_dir "TESTSYM_2025-03-03.canonical.jsonl" in

  let ob_oc = open_out ob_csv in
  output_string ob_oc "15010,200,14990,300\n";
  close_out ob_oc;

  let msg_oc = open_out msg_csv in
  output_string msg_oc "34200.100000000,1,9001,100,15000,1\n";
  output_string msg_oc "34200.200000000,2,9001,40,15000,1\n";
  close_out msg_oc;

  Preprocessor.preprocess_lobster_csv
    ~canonical_jsonl_out:out_jsonl
    ~message_csv:msg_csv
    ~orderbook_csv:ob_csv
    ~output_bin:out_bin
    ();

  let (init_orders, msgs, n_msgs, _, _) = Vms_data.Tvms.decode_dataset out_bin in
  assert (List.length init_orders = 2);
  assert (n_msgs = 2);
  assert (Array.length msgs = 2);
  assert (msgs.(0).order.id = 9001);
  assert (msgs.(1).event_type = Cancel);

  let jic = open_in out_jsonl in
  let lines = ref [] in
  (try
     while true do
       lines := input_line jic :: !lines
     done
   with End_of_file -> close_in jic);
  let lines = List.rev !lines in
  (* 2 synthesized initial snapshot orders + 2 observed feed messages = 4 canonical events *)
  assert (List.length lines = 4);
  let j0 = Yojson.Safe.from_string (List.nth lines 0) in
  let j2 = Yojson.Safe.from_string (List.nth lines 2) in
  let open Yojson.Safe.Util in
  assert (j0 |> member "symbol" |> to_string = "TESTSYM");
  assert (j0 |> member "provenance" |> member "transformation" |> to_string = "Synthesized");
  assert (j0 |> member "provenance" |> member "verified_lineage_depth" |> to_int = 2);
  assert (j2 |> member "provenance" |> member "transformation" |> to_string = "Observed");
  assert (j2 |> member "provenance" |> member "verified_lineage_depth" |> to_int = 1);

  List.iter (fun p -> if Sys.file_exists p then Sys.remove p) [msg_csv; ob_csv; out_bin; out_jsonl];
  Printf.printf "PASSED\n"

let () =
  Printf.printf "=== Running Source-Adapter Conformance Test Suite ===\n";
  test_canonical_schema_conformance ();
  test_provenance_lineage_invariants ();
  test_quality_vs_capability_separation ();
  test_preprocessor_time_parsing ();
  test_lobster_preprocessor_canonical_emission ();
  Printf.printf "=== ALL CONFORMANCE TESTS PASSED SUCCESSFULLY ===\n"
