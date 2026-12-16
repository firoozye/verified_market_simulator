open Models

type sim_feed_t = {
  path : string;
  mutable cb : (Models.message -> unit);
  mutable active : bool;
}

(** Reference mock implementation of Feed_handler.S for simulated feed ingestion. *)
module SimFeedHandler : Feed_handler.S with type t = sim_feed_t = struct
  type t = sim_feed_t

  let init path = {
    path;
    cb = (fun _ -> ());
    active = false;
  }

  let subscribe t callback =
    t.cb <- callback

  let start t =
    t.active <- true

  let stop t =
    t.active <- false
end

type sim_gateway_t = {
  allow_aggressive : bool;
  mutable best_bid : int;
  mutable best_ask : int;
  mutable fill_cb : Execution_gateway.fill_callback;
  mutable cancel_cb : Execution_gateway.cancel_callback;
  mutable action_queue : (int * Models.message) list ref;
  mutable next_id : int ref;
}

(** Reference mock implementation of Execution_gateway.S for simulation test harnesses. *)
module SimExecutionGateway : Execution_gateway.S with type t = sim_gateway_t = struct
  type t = sim_gateway_t

  let init ~allow_aggressive = {
    allow_aggressive;
    best_bid = 0;
    best_ask = 0;
    fill_cb = (fun ~order_id ~size ~price -> ());
    cancel_cb = (fun ~order_id -> ());
    action_queue = ref [];
    next_id = ref 1;
  }

  let update_market_state t ~best_bid ~best_ask =
    t.best_bid <- best_bid;
    t.best_ask <- best_ask

  let submit_limit t ~price ~size ~side =
    let is_crossed =
      if t.allow_aggressive then false
      else match side with
        | Buy -> t.best_ask > 0 && price >= t.best_ask
        | Sell -> t.best_bid > 0 && price <= t.best_bid
    in
    if is_crossed then begin
      Printf.printf "[RISK] Rejected aggressive limit order: side=%s price=%d (best_bid=%d best_ask=%d)\n%!"
        (if side = Buy then "Buy" else "Sell") price t.best_bid t.best_ask;
      ~-1
    end else begin
      let oid = !(t.next_id) in
      t.next_id := oid + 1;
      let msg = {
        event_type = Submit;
        direction = side;
        time_ns = 0;
        order = { id = oid; size; price };
      } in
      t.action_queue := (oid, msg) :: !(t.action_queue);
      oid
    end

  let cancel t ~order_id =
    let msg = {
      event_type = Cancel;
      direction = Buy;
      time_ns = 0;
      order = { id = order_id; size = 0; price = 0 };
    } in
    t.action_queue := (order_id, msg) :: !(t.action_queue);
    ()

  let register_fill_callback t cb =
    t.fill_cb <- cb

  let register_cancel_callback t cb =
    t.cancel_cb <- cb
end
