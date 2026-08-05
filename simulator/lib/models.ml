module OrderId = Int
module Price = Int
module Size = Int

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

let event_type_of_int = function
  | 1 -> Submit
  | 2 -> Cancel
  | 3 -> Delete
  | 4 -> ExecuteVisible
  | 5 -> ExecuteHidden
  | 6 -> CrossTrade
  | 7 -> TradingHalt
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
  time_ns : int;
  order : order;
}

type queue_position_delta = {
  side : side;
  price : Price.t;
  delta : int;
  start_queue_position : int;
}

module OrderMap = Map.Make(OrderId)
module PriceMap = Map.Make(Price)

type price_level = {
  total_volume : int;
  queue_rev : Size_augmented_queue.queue_t;
}

type book = {
  orders : order OrderMap.t;
  bids : price_level PriceMap.t;
  asks : price_level PriceMap.t;
}

let empty_book = { orders = OrderMap.empty; bids = PriceMap.empty; asks = PriceMap.empty }

