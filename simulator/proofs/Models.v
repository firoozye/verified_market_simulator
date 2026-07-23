From Stdlib Require Export ZArith.
From Stdlib Require Export String.

Inductive side : Type :=
  | Buy
  | Sell.

Inductive event_type : Type :=
  | Unknown
  | Submit
  | Cancel
  | Delete
  | ExecuteVisible
  | ExecuteHidden
  | CrossTrade
  | TradingHalt.

Definition event_type_of_int (n : Z) : event_type :=
  match n with
  | 1%Z => Submit
  | 2%Z => Cancel
  | 3%Z => Delete
  | 4%Z => ExecuteVisible
  | 5%Z => ExecuteHidden
  | 6%Z => CrossTrade
  | 7%Z => TradingHalt
  | _ => Unknown
  end.

Definition side_of_int (n : Z) : side :=
  match n with
  | 1%Z => Buy
  | _ => Sell
  end.

Record order : Type := {
  id : Z;
  size : Z;
  price : Z
}.

Record message : Type := {
  event_type_val : event_type;
  direction : side;
  time_ns : Z;
  order_val : order
}.

Record queue_position_delta : Type := {
  delta_side : side;
  delta_price : Z;
  delta_val : Z;
  start_queue_position : Z
}.
