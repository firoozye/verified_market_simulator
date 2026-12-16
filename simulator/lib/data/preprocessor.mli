val adapter_version : string
val parse_lobster_time_ns : string -> int64
val infer_symbol_from_path : string -> string

val preprocess_lobster_csv :
  ?symbol:string ->
  ?canonical_jsonl_out:string ->
  ?canonical_limit:int ->
  message_csv:string ->
  orderbook_csv:string ->
  output_bin:string ->
  unit ->
  unit
