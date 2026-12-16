type capability_level =
  | L1
  | L2
  | L3
  | TradeOnly
  | Derived

type capability_matrix = {
  has_order_ids : bool;
  has_queue_priority : bool;
  has_implied_liquidity : bool;
  max_visible_depth : int option;
}

type canonical_event = {
  schema_version : string;
  event_id : int64;
  exchange_time_ns : int64;
  receive_time_ns : int64;
  symbol : string;
  event_type : Models.event_type;
  side : Models.side option;
  price : Models.Price.t;
  size : Models.Size.t;
  order_id : Models.OrderId.t option;
  capability : capability_level;
  provenance : Provenance.provenance_record;
}

val default_capability : capability_level -> capability_matrix
val capability_to_string : capability_level -> string
val event_type_to_string : Models.event_type -> string
val side_to_string : Models.side -> string

val create_canonical_event :
  ?schema_version:string ->
  ?side:Models.side ->
  event_id:int64 ->
  exchange_time_ns:int64 ->
  receive_time_ns:int64 ->
  symbol:string ->
  event_type:Models.event_type ->
  price:Models.Price.t ->
  size:Models.Size.t ->
  order_id:Models.OrderId.t option ->
  capability:capability_level ->
  provenance:Provenance.provenance_record ->
  unit ->
  canonical_event

val to_message : canonical_event -> Models.message option
val to_yojson : canonical_event -> Yojson.Safe.t
val to_json_string : canonical_event -> string
