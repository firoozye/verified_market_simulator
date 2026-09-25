type quality_metrics = {
  total_messages : int64;
  sequence_gaps : int;
  duplicate_messages : int;
  timestamp_anomalies : int;
  unmatched_cancels : int;
  snapshot_parity_pct : float;
}

type eligibility_tier =
  | FullyEligible_L3
  | PartialEligible_L2
  | Ineligible

val empty_metrics : quality_metrics
val compute_eligibility_tier : quality_metrics -> eligibility_tier
val eligibility_to_string : eligibility_tier -> string
val generate_summary_report : quality_metrics -> string
val to_json_string : quality_metrics -> string
