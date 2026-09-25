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

val create_manifest :
  dataset_name:string ->
  dataset_hash_sha256:string ->
  ?schema_version:string ->
  event_count:int64 ->
  initial_timestamp_ns:int64 ->
  final_timestamp_ns:int64 ->
  ?resync_interval_sec:float ->
  ?rng_seed:int64 ->
  engine_commit_hash:string ->
  unit ->
  manifest

val to_json_string : manifest -> string
val generate_manifest_report : manifest -> string
