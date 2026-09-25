type quality_metrics = {
  total_messages : int64;
  sequence_gaps : int;
  duplicate_messages : int;
  timestamp_anomalies : int;
  unmatched_cancels : int;
  snapshot_parity_pct : float;
}

let empty_metrics = {
  total_messages = 0L;
  sequence_gaps = 0;
  duplicate_messages = 0;
  timestamp_anomalies = 0;
  unmatched_cancels = 0;
  snapshot_parity_pct = 100.0;
}

let generate_summary_report m =
  Printf.sprintf
    "--- Data Quality Audit Report ---\nTotal Messages: %Ld\nSequence Gaps: %d\nDuplicate Messages: %d\nTimestamp Anomalies: %d\nUnmatched Cancels: %d\nSnapshot Parity: %.2f%%\n"
    m.total_messages m.sequence_gaps m.duplicate_messages m.timestamp_anomalies m.unmatched_cancels m.snapshot_parity_pct

let to_json_string m =
  Printf.sprintf
    "{\"total_messages\": %Ld, \"sequence_gaps\": %d, \"duplicate_messages\": %d, \"timestamp_anomalies\": %d, \"unmatched_cancels\": %d, \"snapshot_parity_pct\": %.2f}"
    m.total_messages m.sequence_gaps m.duplicate_messages m.timestamp_anomalies m.unmatched_cancels m.snapshot_parity_pct
