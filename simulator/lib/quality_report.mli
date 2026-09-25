type quality_metrics = {
  total_messages : int64;
  sequence_gaps : int;
  duplicate_messages : int;
  timestamp_anomalies : int;
  unmatched_cancels : int;
  snapshot_parity_pct : float;
}

val empty_metrics : quality_metrics
val generate_summary_report : quality_metrics -> string
val to_json_string : quality_metrics -> string
