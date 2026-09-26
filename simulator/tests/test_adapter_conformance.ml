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
  assert (ev.provenance.transformation = Provenance.Observed);
  Printf.printf "PASSED\n"

let test_provenance_lineage_invariants () =
  Printf.printf "[TEST] Provenance Lineage Invariant Integrity... ";
  let valid_obs = Provenance.create_record
    ~source_file:"feed.csv"
    ~byte_offset:0L
    ~raw_event_code:1
    ~adapter_version:"1.0.0"
    ~transformation:Provenance.Observed
    ~reason:""
  in
  assert (valid_obs.transformation = Provenance.Observed);

  let valid_inf = Provenance.create_record
    ~source_file:"feed.csv"
    ~byte_offset:100L
    ~raw_event_code:4
    ~adapter_version:"1.0.0"
    ~transformation:Provenance.Inferred
    ~reason:"Depth-10 ghost order inference"
  in
  assert (valid_inf.reason <> "");
  Printf.printf "PASSED\n"

let test_preprocessor_time_parsing () =
  Printf.printf "[TEST] Preprocessor Nanosecond Time Parser... ";
  let t1 = Preprocessor.parse_lobster_time_ns "34200.123456789" in
  assert (t1 = 34200123456789L);
  let t2 = Preprocessor.parse_lobster_time_ns "57600" in
  assert (t2 = 57600000000000L);
  Printf.printf "PASSED\n"

let () =
  Printf.printf "=== Running Source-Adapter Conformance Test Suite ===\n";
  test_canonical_schema_conformance ();
  test_provenance_lineage_invariants ();
  test_preprocessor_time_parsing ();
  Printf.printf "=== ALL CONFORMANCE TESTS PASSED SUCCESSFULLY ===\n"
