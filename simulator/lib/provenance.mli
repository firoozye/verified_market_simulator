type transformation_type =
  | Observed
  | Inferred
  | Synthesized
  | Corrected

type provenance_record = {
  source_file : string;
  byte_offset : int64;
  raw_event_code : int;
  adapter_version : string;
  transformation : transformation_type;
  reason : string;
}

val create_record :
  source_file:string ->
  byte_offset:int64 ->
  raw_event_code:int ->
  adapter_version:string ->
  transformation:transformation_type ->
  reason:string ->
  provenance_record

val transformation_to_string : transformation_type -> string
