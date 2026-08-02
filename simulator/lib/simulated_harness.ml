open Models

type sim_feed_t = {
  path : string;
  mutable cb : (Models.message -> unit);
  mutable active : bool;
}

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
  mutable fill_cb : Execution_gateway.fill_callback;
  mutable cancel_cb : Execution_gateway.cancel_callback;
  mutable action_queue : (int * Models.message) list ref;
  mutable next_id : int ref;
}

module SimExecutionGateway : Execution_gateway.S with type t = sim_gateway_t = struct
  type t = sim_gateway_t

  let init () = {
    fill_cb = (fun ~order_id ~size ~price -> ());
    cancel_cb = (fun ~order_id -> ());
    action_queue = ref [];
    next_id = ref 1;
  }

  let submit_limit t ~price ~size ~side =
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
