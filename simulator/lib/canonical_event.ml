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
  price : Models.Price.t;
  size : Models.Size.t;
  order_id : Models.OrderId.t option;
  capability : capability_level;
  provenance : Provenance.provenance_record;
}

let default_capability cap =
  match cap with
  | L3 -> { has_order_ids = true; has_queue_priority = true; has_implied_liquidity = false; max_visible_depth = None }
  | L2 -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = Some 10 }
  | L1 -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = Some 1 }
  | TradeOnly | Derived -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = None }

let create_canonical_event ?(schema_version="1.0.0") ~event_id ~exchange_time_ns ~receive_time_ns ~symbol ~event_type ~price ~size ~order_id ~capability ~provenance () =
  { schema_version; event_id; exchange_time_ns; receive_time_ns; symbol; event_type; price; size; order_id; capability; provenance }
