type manifest = {
  dataset_name : string;
  dataset_hash_sha256 : string;
  schema_version : string;
  event_count : int64;
  initial_timestamp_ns : int64;
  final_timestamp_ns : int64;
  resync_interval_sec : float option;
  rng_seed : int64 option;
  engine_commit_hash : string;
}

let create_manifest ~dataset_name ~dataset_hash_sha256 ?(schema_version="1.0.0") ~event_count ~initial_timestamp_ns ~final_timestamp_ns ?resync_interval_sec ?rng_seed ~engine_commit_hash () =
  { dataset_name; dataset_hash_sha256; schema_version; event_count; initial_timestamp_ns; final_timestamp_ns; resync_interval_sec; rng_seed; engine_commit_hash }

let to_json_string m =
  let resync_str = match m.resync_interval_sec with Some r -> Printf.sprintf "%.2f" r | None -> "null" in
  let seed_str = match m.rng_seed with Some s -> Int64.to_string s | None -> "null" in
  Printf.sprintf
    "{\"dataset_name\": \"%s\", \"dataset_hash_sha256\": \"%s\", \"schema_version\": \"%s\", \"event_count\": %Ld, \"initial_timestamp_ns\": %Ld, \"final_timestamp_ns\": %Ld, \"resync_interval_sec\": %s, \"rng_seed\": %s, \"engine_commit_hash\": \"%s\"}"
    m.dataset_name m.dataset_hash_sha256 m.schema_version m.event_count m.initial_timestamp_ns m.final_timestamp_ns resync_str seed_str m.engine_commit_hash

let generate_manifest_report m =
  Printf.sprintf
    "--- Deterministic Replay Manifest ---\nDataset: %s\nSHA-256 Hash: %s\nSchema Version: %s\nEvent Count: %Ld\nTimestamp Range: %Ld ns -> %Ld ns\nEngine Commit: %s\n"
    m.dataset_name m.dataset_hash_sha256 m.schema_version m.event_count m.initial_timestamp_ns m.final_timestamp_ns m.engine_commit_hash
