module P = Extracted_proofs.Provenance_extracted

type transformation_type = P.transformation_type =
  | Observed
  | Inferred
  | Synthesized
  | Corrected

type verified_lineage_chain = P.lineage_chain

type provenance_record = {
  source_file : string;
  byte_offset : int64;
  raw_event_code : int;
  adapter_version : string;
  transformation : transformation_type;
  reason : string;
  lineage : verified_lineage_chain;
}

let ascii_of_char (c : char) : P.ascii =
  let n = Char.code c in
  P.Ascii (
    (n land 1) <> 0,
    (n land 2) <> 0,
    (n land 4) <> 0,
    (n land 8) <> 0,
    (n land 16) <> 0,
    (n land 32) <> 0,
    (n land 64) <> 0,
    (n land 128) <> 0
  )

let char_of_ascii (P.Ascii (b0, b1, b2, b3, b4, b5, b6, b7)) : char =
  let bit b k = if b then 1 lsl k else 0 in
  Char.chr (
    bit b0 0 lor bit b1 1 lor bit b2 2 lor bit b3 3 lor
    bit b4 4 lor bit b5 5 lor bit b6 6 lor bit b7 7
  )

let coq_string_of_ocaml (s : string) : P.string =
  let acc = ref P.EmptyString in
  for i = String.length s - 1 downto 0 do
    acc := P.String (ascii_of_char s.[i], !acc)
  done;
  !acc

let ocaml_string_of_coq (cs : P.string) : string =
  let buf = Buffer.create 32 in
  let rec loop = function
    | P.EmptyString -> ()
    | P.String (a, rest) ->
        Buffer.add_char buf (char_of_ascii a);
        loop rest
  in
  loop cs;
  Buffer.contents buf

type source_context = {
  ctx_source_file : string;
  ctx_adapter_version : string;
  coq_source_file : P.string;
  coq_adapter_version : P.string;
}

let make_source_context ~source_file ~adapter_version = {
  ctx_source_file = source_file;
  ctx_adapter_version = adapter_version;
  coq_source_file = coq_string_of_ocaml source_file;
  coq_adapter_version = coq_string_of_ocaml adapter_version;
}

let transformation_to_string = function
  | Observed -> "Observed"
  | Inferred -> "Inferred"
  | Synthesized -> "Synthesized"
  | Corrected -> "Corrected"

let create_record_with_context ctx ~byte_offset ~raw_event_code ~transformation ~reason =
  let base_chain =
    P.create_initial_chain
      ctx.coq_source_file
      (Int64.to_int byte_offset)
      raw_event_code
      ctx.coq_adapter_version
  in
  let lineage =
    match transformation with
    | Observed when reason = "" -> base_chain
    | _ ->
        P.append_record
          base_chain
          transformation
          ctx.coq_adapter_version
          (coq_string_of_ocaml reason)
  in
  {
    source_file = ctx.ctx_source_file;
    byte_offset;
    raw_event_code;
    adapter_version = ctx.ctx_adapter_version;
    transformation;
    reason;
    lineage;
  }

let create_record ~source_file ~byte_offset ~raw_event_code ~adapter_version ~transformation ~reason =
  let ctx = make_source_context ~source_file ~adapter_version in
  create_record_with_context ctx ~byte_offset ~raw_event_code ~transformation ~reason

let append_transformation (r : provenance_record) ~transformation ~adapter_version ~reason =
  let lineage =
    P.append_record
      r.lineage
      transformation
      (coq_string_of_ocaml adapter_version)
      (coq_string_of_ocaml reason)
  in
  { r with adapter_version; transformation; reason; lineage }

let lineage_length (r : provenance_record) =
  List.length r.lineage.P.records

let root_source_of_lineage (r : provenance_record) =
  ocaml_string_of_coq r.lineage.P.root_source_file

let root_offset_of_lineage (r : provenance_record) =
  r.lineage.P.root_byte_offset

let to_yojson (r : provenance_record) : Yojson.Safe.t =
  `Assoc [
    ("source_file", `String r.source_file);
    ("byte_offset", `Intlit (Int64.to_string r.byte_offset));
    ("raw_event_code", `Int r.raw_event_code);
    ("adapter_version", `String r.adapter_version);
    ("transformation", `String (transformation_to_string r.transformation));
    ("reason", `String r.reason);
    ("verified_lineage_depth", `Int (lineage_length r));
  ]
