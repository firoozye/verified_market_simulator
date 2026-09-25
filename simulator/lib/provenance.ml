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

let transformation_to_string = function
  | Observed -> "Observed"
  | Inferred -> "Inferred"
  | Synthesized -> "Synthesized"
  | Corrected -> "Corrected"

let create_record ~source_file ~byte_offset ~raw_event_code ~adapter_version ~transformation ~reason =
  { source_file; byte_offset; raw_event_code; adapter_version; transformation; reason }
