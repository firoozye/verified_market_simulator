val parse_lobster_time_ns : string -> int64

val preprocess_lobster_csv :
  message_csv:string ->
  orderbook_csv:string ->
  output_bin:string ->
  unit
