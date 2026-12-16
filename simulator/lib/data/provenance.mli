type transformation_type = Extracted_proofs.Provenance_extracted.transformation_type =
  | Observed
  | Inferred
  | Synthesized
  | Corrected

type verified_lineage_chain = Extracted_proofs.Provenance_extracted.lineage_chain

type provenance_record = {
  source_file : string;
  byte_offset : int64;
  raw_event_code : int;
  adapter_version : string;
  transformation : transformation_type;
  reason : string;
  lineage : verified_lineage_chain;
}

type source_context

val make_source_context : source_file:string -> adapter_version:string -> source_context

val coq_string_of_ocaml : string -> Extracted_proofs.Provenance_extracted.string
val ocaml_string_of_coq : Extracted_proofs.Provenance_extracted.string -> string

val create_record :
  source_file:string ->
  byte_offset:int64 ->
  raw_event_code:int ->
  adapter_version:string ->
  transformation:transformation_type ->
  reason:string ->
  provenance_record

val create_record_with_context :
  source_context ->
  byte_offset:int64 ->
  raw_event_code:int ->
  transformation:transformation_type ->
  reason:string ->
  provenance_record

val append_transformation :
  provenance_record ->
  transformation:transformation_type ->
  adapter_version:string ->
  reason:string ->
  provenance_record

val lineage_length : provenance_record -> int
val root_source_of_lineage : provenance_record -> string
val root_offset_of_lineage : provenance_record -> int
val transformation_to_string : transformation_type -> string
val to_yojson : provenance_record -> Yojson.Safe.t
