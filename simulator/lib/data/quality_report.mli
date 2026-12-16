type quality_metrics = {
  feed_capability : Canonical_event.capability_level;
  total_messages : int64;
  sequence_gaps : int option;
  duplicate_messages : int option;
  timestamp_anomalies : int;
  unmatched_cancels : int;
  snapshot_parity_pct : float option;
}

type quality_grade =
  | Clean
  | Degraded
  | Ineligible

val empty_metrics : quality_metrics
val compute_quality_grade : quality_metrics -> quality_grade
val quality_grade_to_string : quality_grade -> string
val generate_summary_report : quality_metrics -> string
val to_json_string : quality_metrics -> string
