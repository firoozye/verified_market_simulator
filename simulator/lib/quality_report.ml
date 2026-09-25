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

let empty_metrics = {
  total_messages = 0L;
  sequence_gaps = 0;
  duplicate_messages = 0;
  timestamp_anomalies = 0;
  unmatched_cancels = 0;
  snapshot_parity_pct = 100.0;
}

let compute_eligibility_tier m =
  if m.snapshot_parity_pct >= 99.9 && m.sequence_gaps = 0 && m.timestamp_anomalies = 0 then
    FullyEligible_L3
  else if m.snapshot_parity_pct >= 95.0 && m.sequence_gaps <= 100 then
    PartialEligible_L2
  else
    Ineligible

let eligibility_to_string = function
  | FullyEligible_L3 -> "FullyEligible_L3 (Full L3 Verified Queue Priority)"
  | PartialEligible_L2 -> "PartialEligible_L2 (L2 Depth Snapshot Backtest)"
  | Ineligible -> "Ineligible (High Gap Rate / Corrupt Stream)"

let generate_summary_report m =
  let tier = compute_eligibility_tier m in
  Printf.sprintf
    "--- Data Quality Audit Report ---\nTotal Messages: %Ld\nSequence Gaps: %d\nDuplicate Messages: %d\nTimestamp Anomalies: %d\nUnmatched Cancels: %d\nSnapshot Parity: %.2f%%\nEligibility Tier: %s\n"
    m.total_messages m.sequence_gaps m.duplicate_messages m.timestamp_anomalies m.unmatched_cancels m.snapshot_parity_pct (eligibility_to_string tier)

let to_json_string m =
  let tier = compute_eligibility_tier m in
  Printf.sprintf
    "{\"total_messages\": %Ld, \"sequence_gaps\": %d, \"duplicate_messages\": %d, \"timestamp_anomalies\": %d, \"unmatched_cancels\": %d, \"snapshot_parity_pct\": %.2f, \"eligibility_tier\": \"%s\"}"
    m.total_messages m.sequence_gaps m.duplicate_messages m.timestamp_anomalies m.unmatched_cancels m.snapshot_parity_pct (eligibility_to_string tier)
