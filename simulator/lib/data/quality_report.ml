type quality_metrics = {
  feed_capability : Canonical_event.capability_level;
  total_messages : int64;
  (* None: the input format carries no sequence numbers, so this cannot be measured. *)
  sequence_gaps : int option;
  duplicate_messages : int option;
  (* Messages whose timestamp is earlier than the previous message's. *)
  timestamp_anomalies : int;
  (* Cancel, Delete and ExecuteVisible messages whose target order is not in the book. *)
  unmatched_cancels : int;
  (* None: no verification file was given, so parity was not checked. *)
  snapshot_parity_pct : float option;
}

type quality_grade =
  | Clean
  | Degraded
  | Ineligible

let empty_metrics = {
  feed_capability = Canonical_event.L3;
  total_messages = 0L;
  sequence_gaps = None;
  duplicate_messages = None;
  timestamp_anomalies = 0;
  unmatched_cancels = 0;
  snapshot_parity_pct = None;
}

(* Feed capability (L1/L2/L3/TradeOnly/Derived) is reported independently of data hygiene.
   Quality grades reflect empirical anomaly rates without relabelling noisy L3 feeds as L2. *)
let compute_quality_grade m =
  let gaps = Option.value ~default:0 m.sequence_gaps in
  let parity = Option.value ~default:100.0 m.snapshot_parity_pct in
  let unmatched_pct = 100.0 *. float_of_int m.unmatched_cancels /. Int64.to_float (Int64.max 1L m.total_messages) in
  if unmatched_pct > 1.0 then Ineligible
  else if parity >= 99.9 && gaps = 0 && m.timestamp_anomalies = 0 && m.unmatched_cancels = 0 then
    Clean
  else if parity >= 95.0 && gaps <= 100 then
    Degraded
  else
    Ineligible

let quality_grade_to_string = function
  | Clean -> "Clean (Zero Detected Anomalies)"
  | Degraded -> "Degraded (Anomalies Within Tolerance)"
  | Ineligible -> "Ineligible (High Anomaly / Gap Rate)"

let generate_summary_report m =
  let grade = compute_quality_grade m in
  let cap_str = Canonical_event.capability_to_string m.feed_capability in
  let count = function Some n -> string_of_int n | None -> "not measured (no sequence numbers in input)" in
  let parity = match m.snapshot_parity_pct with
    | Some p -> Printf.sprintf "%.2f%%" p
    | None -> "not checked (no -verify file)" in
  Printf.sprintf
    "--- Data Quality & Capability Report ---\nFeed Capability: %s\nTotal Messages: %Ld\nSequence Gaps: %s\nDuplicate Messages: %s\nTimestamp Anomalies: %d\nUnmatched Cancels: %d\nSnapshot Parity: %s\nQuality Grade: %s\n"
    cap_str m.total_messages (count m.sequence_gaps) (count m.duplicate_messages) m.timestamp_anomalies m.unmatched_cancels parity (quality_grade_to_string grade)

let to_json_string m =
  let grade = compute_quality_grade m in
  let cap_str = Canonical_event.capability_to_string m.feed_capability in
  let count = function Some n -> string_of_int n | None -> "null" in
  let parity = match m.snapshot_parity_pct with Some p -> Printf.sprintf "%.2f" p | None -> "null" in
  Printf.sprintf
    "{\"feed_capability\": \"%s\", \"total_messages\": %Ld, \"sequence_gaps\": %s, \"duplicate_messages\": %s, \"timestamp_anomalies\": %d, \"unmatched_cancels\": %d, \"snapshot_parity_pct\": %s, \"quality_grade\": \"%s\"}"
    cap_str m.total_messages (count m.sequence_gaps) (count m.duplicate_messages) m.timestamp_anomalies m.unmatched_cancels parity (quality_grade_to_string grade)
