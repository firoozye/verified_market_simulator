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

let default_capability cap =
  match cap with
  | L3 -> { has_order_ids = true; has_queue_priority = true; has_implied_liquidity = false; max_visible_depth = None }
  | L2 -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = Some 10 }
  | L1 -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = Some 1 }
  | TradeOnly | Derived -> { has_order_ids = false; has_queue_priority = false; has_implied_liquidity = false; max_visible_depth = None }

let capability_to_string = function
  | L1 -> "L1"
  | L2 -> "L2"
  | L3 -> "L3"
  | TradeOnly -> "TradeOnly"
  | Derived -> "Derived"

let event_type_to_string = function
  | Models.Unknown -> "Unknown"
  | Models.Submit -> "Submit"
  | Models.Cancel -> "Cancel"
  | Models.Delete -> "Delete"
  | Models.ExecuteVisible -> "ExecuteVisible"
  | Models.ExecuteHidden -> "ExecuteHidden"
  | Models.CrossTrade -> "CrossTrade"
  | Models.TradingHalt -> "TradingHalt"

let side_to_string = function
  | Models.Buy -> "Buy"
  | Models.Sell -> "Sell"

let create_canonical_event ?(schema_version="1.0.0") ?side ~event_id ~exchange_time_ns ~receive_time_ns ~symbol ~event_type ~price ~size ~order_id ~capability ~provenance () =
  { schema_version; event_id; exchange_time_ns; receive_time_ns; symbol; event_type; side; price; size; order_id; capability; provenance }

let to_message (ev : canonical_event) : Models.message option =
  match ev.side, ev.order_id with
  | Some direction, Some id ->
      Some {
        Models.event_type = ev.event_type;
        direction;
        time_ns = Int64.to_int ev.exchange_time_ns;
        order = { Models.id = id; size = ev.size; price = ev.price };
      }
  | _ -> None

let to_yojson (ev : canonical_event) : Yojson.Safe.t =
  `Assoc [
    ("schema_version", `String ev.schema_version);
    ("event_id", `Intlit (Int64.to_string ev.event_id));
    ("exchange_time_ns", `Intlit (Int64.to_string ev.exchange_time_ns));
    ("receive_time_ns", `Intlit (Int64.to_string ev.receive_time_ns));
    ("symbol", `String ev.symbol);
    ("event_type", `String (event_type_to_string ev.event_type));
    ("side", match ev.side with Some s -> `String (side_to_string s) | None -> `Null);
    ("price", `Int ev.price);
    ("size", `Int ev.size);
    ("order_id", match ev.order_id with Some id -> `Int id | None -> `Null);
    ("capability", `String (capability_to_string ev.capability));
    ("provenance", Provenance.to_yojson ev.provenance);
  ]

let to_json_string (ev : canonical_event) : string =
  Yojson.Safe.to_string (to_yojson ev)
