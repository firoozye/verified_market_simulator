type record = {
  time_ns : int;
  event_type : string;
  direction : string;
  price : int;
  size : int;
  best_bid : int;
  best_ask : int;
  position : int;
  pnl : float;
  slippage : int;
}

type t

(* Creates a new backtest recorder writing to the specified file path, writing the header line *)
val create : string -> t

(* Writes a single backtest record to the CSV file *)
val write_record : t -> record -> unit

(* Closes the recorder and flushes all pending file outputs *)
val close : t -> unit
