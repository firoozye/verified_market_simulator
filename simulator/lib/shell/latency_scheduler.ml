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
  | PostOnlyCrossReject of { order_id : int; limit_price : int; touch_price : int }

type audit_entry = {
  engine_id : int;
  t_obs : int;
  last_seen_seq_exch : int;
  t_exch_arr : int;
  view : feed_view;
  conflict : conflict_kind option;
}

type 'a scheduled = {
  deliver_ns : int;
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

type ('feed, 'act) t = {
  feed_view : feed_view;
  preserve_feed_order : bool;
  last_feed_deliver_ns : int;
  next_feed_local_seq : int;
  next_action_seq : int;
  feed_stream : stream_state;
  order_stream : stream_state;
  feeds : 'feed scheduled list;
  actions : 'act scheduled list;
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

let safe_add_ns base delta =
  let d = max 0 delta in
  if base >= 0 && base > max_int - d then max_int else base + d

let create ~feed_view ~feed_latency ~order_latency ?(preserve_feed_order = true) ?order_seed ~seed () =
  validate_latency_model feed_latency;
  validate_latency_model order_latency;
  let o_seed = match order_seed with Some s -> s | None -> seed + 1 in
  {
    feed_view;
    preserve_feed_order;
    last_feed_deliver_ns = min_int;
    next_feed_local_seq = 0;
    next_action_seq = 0;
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
    feeds = [];
    actions = [];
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

let rec insert_sorted item = function
  | [] -> [ item ]
  | x :: xs as l ->
      if item.deliver_ns < x.deliver_ns
         || (item.deliver_ns = x.deliver_ns && item.local_seq < x.local_seq)
      then item :: l
      else x :: insert_sorted item xs

let rec pop_ready up_to acc = function
  | x :: xs when x.deliver_ns <= up_to -> pop_ready up_to (x :: acc) xs
  | rest -> (List.rev acc, rest)

let schedule_feed st ~t_exch ~seq_exch payload =
  let raw_obs = safe_add_ns t_exch (draw_feed_latency_ns st ~t_exch) in
  let t_obs =
    if st.preserve_feed_order && st.last_feed_deliver_ns <> min_int then
      max raw_obs st.last_feed_deliver_ns
    else
      raw_obs
  in
  let item = { deliver_ns = t_obs; origin_obs_ns = t_obs; seq_exch; local_seq = st.next_feed_local_seq; payload } in
  ( {
      st with
      last_feed_deliver_ns = t_obs;
      next_feed_local_seq = st.next_feed_local_seq + 1;
      feeds = insert_sorted item st.feeds;
    },
    t_obs )

let next_feed_deliver_ns st =
  match st.feeds with x :: _ -> Some x.deliver_ns | [] -> None

let pop_ready_feeds st ~up_to_obs_ns =
  let ready, rest = pop_ready up_to_obs_ns [] st.feeds in
  (ready, { st with feeds = rest })

let schedule_action st ~t_exch ~t_obs ~last_seen_seq payload =
  let t_arr = safe_add_ns t_obs (draw_order_latency_ns st ~t_exch) in
  let item = { deliver_ns = t_arr; origin_obs_ns = t_obs; seq_exch = last_seen_seq; local_seq = st.next_action_seq; payload } in
  ( {
      st with
      next_action_seq = st.next_action_seq + 1;
      actions = insert_sorted item st.actions;
    },
    t_arr )

let next_action_deliver_ns st =
  match st.actions with x :: _ -> Some x.deliver_ns | [] -> None

let pop_ready_actions st ~up_to_exch_ns =
  let ready, rest = pop_ready up_to_exch_ns [] st.actions in
  (ready, { st with actions = rest })

let record_audit st entry =
  { st with audits_rev = entry :: st.audits_rev }

let audit_log st = List.rev st.audits_rev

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
