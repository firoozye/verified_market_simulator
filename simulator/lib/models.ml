module OrderId = Int64
module Price = Int64
module Size = Int64

type side = Buy | Sell

type event_type =
  | Unknown
  | Submit
  | Cancel
  | Delete
  | ExecuteVisible
  | ExecuteHidden
  | CrossTrade
  | TradingHalt
  | SubmitIOC

let event_type_of_int = function
  | 1 -> Submit
  | 2 -> Cancel
  | 3 -> Delete
  | 4 -> ExecuteVisible
  | 5 -> ExecuteHidden
  | 6 -> CrossTrade
  | 7 -> TradingHalt
  | 8 -> SubmitIOC
  | _ -> Unknown

let side_of_int = function
  | 1 -> Buy
  | -1 -> Sell
  | _ -> Buy

type order = {
  id : OrderId.t;
  size : Size.t;
  price : Price.t;
}

type message = {
  event_type : event_type;
  direction : side;
  time_ns : int64;
  order : order;
}

type queue_position_delta = {
  side : side;
  price : Price.t;
  delta : int64;
  start_queue_position : int64;
}
