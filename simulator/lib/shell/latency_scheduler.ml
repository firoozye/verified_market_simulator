type feed_view =
  | L3
  | EventL2
  | ConflatedL2 of int
  | TopNL2 of int

type latency_model =
  | Deterministic of int
  | Uniform of { min_ns : int; max_ns : int }
  | Exponential of { mean_ns : float }
  | Empirical of int array
  | HawkesModulated of {
      base : latency_model;
      alpha : float;
      beta_per_ns : float;
      gain_ns : float;
    }
  | Custom of (Random.State.t -> t_exch:int -> burst_lambda:float -> int)

type conflict_kind =
  | TooLateToCancel of { order_id : int; filled_before_arrival : int }
  | PartialCancelTrimmed of { order_id : int; requested_cancel : int; remaining : int }
  | AlreadyCancelledOrInactive of { order_id : int }
  | UnknownOrderId of { order_id : int }
  | UnsupportedAction of { order_id : int }
  | DuplicateOrderId of { order_id : int }
  | InvalidQuantity of { order_id : int; qty : int }
  | OrderSidePriceMismatch of { order_id : int }
  | PostOnlyCrossReject of { order_id : int; limit_price : int; touch_price : int }

type audit_entry = {
  occ_id : int;
  engine_id : int;
  order_id : int;
  action_type : Models.event_type;
  exch_origin_ns : int;
  t_obs : int;
  last_seen_seq_exch : int;
  t_exch_arr : int;
  view : feed_view;
  authorized : bool;
  applied_to_book : bool;
  conflict : conflict_kind option;
}

type 'a scheduled = {
  occ_id : int;
  deliver_ns : int;
  exch_origin_ns : int;
  origin_obs_ns : int;
  seq_exch : int;
  local_seq : int;
  payload : 'a;
}

type stream_state = {
  model : latency_model;
  rng : Random.State.t;
  last_exch_ns : int option;
  burst_lambda : float;
}

module CS = Extracted_proofs.Causal_scheduler_extracted

type next_due_kind =
  | DueAction of int
  | DueFeed of int
  | DueNone

type lifecycle_status =
  | LifeActive of int
  | LifeFilled of int
  | LifeCancelled
  | LifeNotSubmitted
  | LifeSidePriceMismatch

type ('feed, 'act) t = {
  feed_view : feed_view;
  preserve_feed_order : bool;
  feed_stream : stream_state;
  order_stream : stream_state;
  core : ('feed, 'act) CS.sched_state;
  full_audits_rev : audit_entry list;
  audits_rev : audit_entry list;
}

let rec validate_latency_model = function
  | Deterministic ns ->
      if ns < 0 then invalid_arg "Latency_scheduler: Deterministic latency must be >= 0"
  | Uniform { min_ns; max_ns } ->
      if min_ns < 0 || max_ns < min_ns then
        invalid_arg "Latency_scheduler: Uniform requires 0 <= min_ns <= max_ns"
  | Exponential { mean_ns } ->
      if not (Float.is_finite mean_ns) || mean_ns < 0.0 then
        invalid_arg "Latency_scheduler: Exponential mean_ns must be finite and >= 0"
  | Empirical samples ->
      Array.iter (fun ns ->
        if ns < 0 then invalid_arg "Latency_scheduler: Empirical sample must be >= 0"
      ) samples
  | HawkesModulated { base; alpha; beta_per_ns; gain_ns } ->
      validate_latency_model base;
      if not (Float.is_finite alpha && Float.is_finite beta_per_ns && Float.is_finite gain_ns)
         || alpha < 0.0 || beta_per_ns < 0.0 || gain_ns < 0.0 then
        invalid_arg "Latency_scheduler: Hawkes parameters must be finite and >= 0"
  | Custom _ -> ()

let safe_add_ns base delta = CS.safe_add_ns base delta

let create ~feed_view ~feed_latency ~order_latency ?(preserve_feed_order = true) ?order_seed ~seed () =
  validate_latency_model feed_latency;
  validate_latency_model order_latency;
  let o_seed = match order_seed with Some s -> s | None -> seed + 1 in
  {
    feed_view;
    preserve_feed_order;
    feed_stream = {
      model = feed_latency;
      rng = Random.State.make [| seed |];
      last_exch_ns = None;
      burst_lambda = 0.0;
    };
    order_stream = {
      model = order_latency;
      rng = Random.State.make [| o_seed |];
      last_exch_ns = None;
      burst_lambda = 0.0;
    };
    core = CS.create_sched preserve_feed_order;
    full_audits_rev = [];
    audits_rev = [];
  }

let advance_stream s ~t_exch =
  let beta, alpha =
    match s.model with
    | HawkesModulated h -> (h.beta_per_ns, h.alpha)
    | _ -> (0.0, 1.0)
  in
  let decayed =
    match s.last_exch_ns with
    | None -> 0.0
    | Some prev ->
        let dt = float_of_int (max 0 (t_exch - prev)) in
        if beta > 0.0 then s.burst_lambda *. exp (-.beta *. dt) else 0.0
  in
  { s with last_exch_ns = Some t_exch; burst_lambda = decayed +. alpha }

let on_feed_exchange_event st ~t_exch =
  { st with feed_stream = advance_stream st.feed_stream ~t_exch }

let on_order_exchange_event st ~t_exch =
  { st with order_stream = advance_stream st.order_stream ~t_exch }

let on_exchange_event st ~t_exch =
  {
    st with
    feed_stream = advance_stream st.feed_stream ~t_exch;
    order_stream = advance_stream st.order_stream ~t_exch;
  }

let feed_burst_intensity st = st.feed_stream.burst_lambda
let order_burst_intensity st = st.order_stream.burst_lambda

let clamp_nonneg_float_to_ns x =
  if not (Float.is_finite x) || x >= float_of_int max_int then max_int
  else if x <= 0.0 then 0
  else int_of_float (Float.round x)

let rec draw_latency rng ~t_exch ~burst_lambda = function
  | Deterministic ns -> max 0 ns
  | Uniform { min_ns; max_ns } ->
      let lo = max 0 min_ns in
      let hi = max lo max_ns in
      if hi = lo then lo
      else
        let span = Int64.add (Int64.sub (Int64.of_int hi) (Int64.of_int lo)) 1L in
        let r = Random.State.int64 rng span in
        safe_add_ns lo (Int64.to_int (min r (Int64.of_int max_int)))
  | Exponential { mean_ns } ->
      if mean_ns <= 0.0 then 0
      else
        let u = max 1e-12 (1.0 -. Random.State.float rng 1.0) in
        clamp_nonneg_float_to_ns (-.mean_ns *. log u)
  | Empirical samples ->
      let n = Array.length samples in
      if n = 0 then 0 else max 0 samples.(Random.State.int rng n)
  | HawkesModulated { base; gain_ns; _ } ->
      let b = draw_latency rng ~t_exch ~burst_lambda base in
      let extra = clamp_nonneg_float_to_ns (gain_ns *. burst_lambda) in
      safe_add_ns b extra
  | Custom f -> max 0 (f rng ~t_exch ~burst_lambda)

let draw_feed_latency_ns st ~t_exch =
  draw_latency st.feed_stream.rng ~t_exch ~burst_lambda:st.feed_stream.burst_lambda st.feed_stream.model

let draw_order_latency_ns st ~t_exch =
  draw_latency st.order_stream.rng ~t_exch ~burst_lambda:st.order_stream.burst_lambda st.order_stream.model

let of_cs_sched (s : 'a CS.scheduled) : 'a scheduled =
  {
    occ_id = s.CS.sched_occ_id;
    deliver_ns = s.CS.sched_deliver_ns;
    exch_origin_ns = s.CS.sched_exch_origin_ns;
    origin_obs_ns = s.CS.sched_origin_obs_ns;
    seq_exch = s.CS.sched_seq_exch;
    local_seq = s.CS.sched_local_seq;
    payload = s.CS.sched_payload;
  }

let schedule_feed st ~t_exch ~seq_exch payload =
  let delay = draw_feed_latency_ns st ~t_exch in
  match CS.schedule_feed_delay st.core t_exch delay seq_exch payload with
  | Some (core', t_obs) -> ({ st with core = core' }, t_obs)
  | None -> invalid_arg "Latency_scheduler.schedule_feed: causal violation"

let next_feed_deliver_ns st = CS.next_feed_deliver_ns st.core

let pop_ready_feeds st ~up_to_obs_ns =
  let ready, core' = CS.pop_ready_feeds st.core up_to_obs_ns in
  (List.map of_cs_sched ready, { st with core = core' })

let ack_feed_delivery st ~seq_exch =
  { st with core = CS.ack_feed_delivery st.core seq_exch }

let last_delivered_seq_exch st = st.core.CS.last_delivered_seq_exch
let max_delivered_seq_exch st = st.core.CS.max_delivered_seq_exch

let next_due st ~up_to_ns =
  match CS.next_due st.core up_to_ns with
  | CS.DueAction t -> DueAction t
  | CS.DueFeed t -> DueFeed t
  | CS.DueNone -> DueNone

let schedule_action st ~t_exch ~t_obs ~last_seen_seq payload =
  let delay = draw_order_latency_ns st ~t_exch in
  let core_in =
    match st.core.CS.last_delivered_seq_exch with
    | Some _ -> st.core
    | None -> CS.ack_feed_delivery st.core last_seen_seq
  in
  match CS.schedule_action_delay core_in t_exch t_obs 0 delay payload with
  | Some (core', t_arr) -> ({ st with core = core' }, t_arr)
  | None -> invalid_arg "Latency_scheduler.schedule_action: causal violation"

let schedule_action_from_ack st ~t_exch ~t_obs payload =
  let delay = draw_order_latency_ns st ~t_exch in
  match CS.schedule_action_delay st.core t_exch t_obs 0 delay payload with
  | Some (core', t_arr) -> ({ st with core = core' }, t_arr)
  | None -> invalid_arg "Latency_scheduler.schedule_action_from_ack: causal violation"

let next_action_deliver_ns st = CS.next_action_deliver_ns st.core

let pop_ready_actions st ~up_to_exch_ns =
  let ready, core' = CS.pop_ready_actions st.core up_to_exch_ns in
  (List.map of_cs_sched ready, { st with core = core' })

let to_cs_lifecycle = function
  | LifeActive rem -> CS.LifeActive rem
  | LifeFilled fqty -> CS.LifeFilled fqty
  | LifeCancelled -> CS.LifeCancelled
  | LifeNotSubmitted -> CS.LifeNotSubmitted
  | LifeSidePriceMismatch -> CS.LifeSidePriceMismatch

let of_cs_conflict = function
  | CS.TooLateToCancel (oid, fqty) -> TooLateToCancel { order_id = oid; filled_before_arrival = fqty }
  | CS.PartialCancelTrimmed (oid, req, rem) -> PartialCancelTrimmed { order_id = oid; requested_cancel = req; remaining = rem }
  | CS.AlreadyCancelledOrInactive oid -> AlreadyCancelledOrInactive { order_id = oid }
  | CS.UnknownOrderId oid -> UnknownOrderId { order_id = oid }
  | CS.UnsupportedAction oid -> UnsupportedAction { order_id = oid }
  | CS.DuplicateOrderId oid -> DuplicateOrderId { order_id = oid }
  | CS.InvalidQuantity (oid, qty) -> InvalidQuantity { order_id = oid; qty }
  | CS.OrderSidePriceMismatch oid -> OrderSidePriceMismatch { order_id = oid }

let authorize_action st ~engine_id (act_item : Models.message scheduled) status =
  let cs_item : Models.message CS.scheduled = {
    CS.sched_occ_id = act_item.occ_id;
    sched_deliver_ns = act_item.deliver_ns;
    sched_exch_origin_ns = act_item.exch_origin_ns;
    sched_origin_obs_ns = act_item.origin_obs_ns;
    sched_decision_ns = act_item.origin_obs_ns;
    sched_send_ns = act_item.origin_obs_ns;
    sched_seq_exch = act_item.seq_exch;
    sched_local_seq = act_item.local_seq;
    sched_payload = act_item.payload;
  } in
  let cs_entry, authorized = CS.audit_action_step engine_id cs_item (to_cs_lifecycle status) in
  let conflict = Option.map of_cs_conflict cs_entry.CS.audit_conflict in
  let entry = {
    occ_id = cs_entry.CS.audit_occ_id;
    engine_id = cs_entry.CS.audit_engine_id;
    order_id = cs_entry.CS.audit_order_id;
    action_type = cs_entry.CS.audit_action_type;
    exch_origin_ns = cs_entry.CS.audit_exch_origin_ns;
    t_obs = cs_entry.CS.audit_t_obs;
    last_seen_seq_exch = cs_entry.CS.audit_last_seen_seq;
    t_exch_arr = cs_entry.CS.audit_t_exch_arr;
    view = st.feed_view;
    authorized;
    applied_to_book = false;
    conflict;
  } in
  (entry, authorized)

let commit_action_audit st entry ~applied_to_book =
  let entry' = { entry with applied_to_book } in
  let audits_rev' = match entry'.conflict with Some _ -> entry' :: st.audits_rev | None -> st.audits_rev in
  { st with full_audits_rev = entry' :: st.full_audits_rev; audits_rev = audits_rev' }

let record_audit st entry =
  { st with full_audits_rev = entry :: st.full_audits_rev; audits_rev = entry :: st.audits_rev }

let audit_log st = List.rev st.audits_rev
let full_audit_log st = List.rev st.full_audits_rev

let string_of_feed_view = function
  | L3 -> "L3"
  | EventL2 -> "EventL2"
  | ConflatedL2 ns -> Printf.sprintf "ConflatedL2(%dns)" ns
  | TopNL2 n -> Printf.sprintf "TopNL2(%d)" n

let string_of_conflict = function
  | TooLateToCancel { order_id; filled_before_arrival } ->
      Printf.sprintf "TooLateToCancel(oid=%d,filled=%d)" order_id filled_before_arrival
  | PartialCancelTrimmed { order_id; requested_cancel; remaining } ->
      Printf.sprintf "PartialCancelTrimmed(oid=%d,req=%d,rem=%d)" order_id requested_cancel remaining
  | AlreadyCancelledOrInactive { order_id } ->
      Printf.sprintf "AlreadyCancelledOrInactive(oid=%d)" order_id
  | UnknownOrderId { order_id } ->
      Printf.sprintf "UnknownOrderId(oid=%d)" order_id
  | UnsupportedAction { order_id } ->
      Printf.sprintf "UnsupportedAction(oid=%d)" order_id
  | DuplicateOrderId { order_id } ->
      Printf.sprintf "DuplicateOrderId(oid=%d)" order_id
  | InvalidQuantity { order_id; qty } ->
      Printf.sprintf "InvalidQuantity(oid=%d,qty=%d)" order_id qty
  | OrderSidePriceMismatch { order_id } ->
      Printf.sprintf "OrderSidePriceMismatch(oid=%d)" order_id
  | PostOnlyCrossReject { order_id; limit_price; touch_price } ->
      Printf.sprintf "PostOnlyCrossReject(oid=%d,px=%d,touch=%d)" order_id limit_price touch_price

let csv_escape s =
  if String.contains s ',' || String.contains s '"' || String.contains s '\n' then
    let buf = Buffer.create (String.length s + 4) in
    Buffer.add_char buf '"';
    String.iter (fun c ->
      if c = '"' then Buffer.add_string buf "\"\"" else Buffer.add_char buf c
    ) s;
    Buffer.add_char buf '"';
    Buffer.contents buf
  else s

let write_audit_csv path st =
  let oc = open_out path in
  Printf.fprintf oc "engine_id,t_obs,last_seen_seq_exch,t_exch_arr,view,conflict\n";
  List.iter (fun e ->
    let c_str = match e.conflict with None -> "" | Some c -> string_of_conflict c in
    Printf.fprintf oc "%d,%d,%d,%d,%s,%s\n"
      e.engine_id e.t_obs e.last_seen_seq_exch e.t_exch_arr
      (csv_escape (string_of_feed_view e.view))
      (csv_escape c_str)
  ) (audit_log st);
  flush oc;
  close_out oc
