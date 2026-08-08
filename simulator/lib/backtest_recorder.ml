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

type t = {
  oc : out_channel;
}

let create path =
  let oc = open_out path in
  Printf.fprintf oc "time_ns,event_type,direction,price,size,best_bid,best_ask,position,pnl,slippage\n";
  { oc }

let write_record t r =
  Printf.fprintf t.oc "%d,%s,%s,%d,%d,%d,%d,%d,%.4f,%d\n"
    r.time_ns
    r.event_type
    r.direction
    r.price
    r.size
    r.best_bid
    r.best_ask
    r.position
    r.pnl
    r.slippage

let close t =
  flush t.oc;
  close_out t.oc
