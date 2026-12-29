(** Two-clock feed-delivery scheduler and causal audit types.

    Decouples the authoritative exchange clock (t_exch, seq_exch) from the
    strategy observation clock (t_obs = t_exch + tau_feed) and outbound
    order-entry/cancel latency (t_exch_arr = t_obs + tau_order).
    Feed and order streams use independent RNGs and burst intensities. *)

type feed_view =
  | L3
  | EventL2
  | ConflatedL2 of int  (** Bucket width in nanoseconds *)
  | TopNL2 of int       (** Depth truncation N levels per side *)

type latency_model =
  | Deterministic of int
  | Uniform of { min_ns : int; max_ns : int }
  | Exponential of { mean_ns : float }
  | Empirical of int array
      (** Uniform random sample from an empirical latency trace (in ns) *)
  | HawkesModulated of {
      base : latency_model;
      alpha : float;        (** Intensity jump per exchange event *)
      beta_per_ns : float;  (** Exponential decay rate per nanosecond *)
      gain_ns : float;      (** Added latency per unit burst intensity *)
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

type ('feed, 'act) t

(** Overflow-safe non-negative delay addition (saturates at max_int). *)
val safe_add_ns : int -> int -> int

val create :
  feed_view:feed_view ->
  feed_latency:latency_model ->
  order_latency:latency_model ->
  ?preserve_feed_order:bool ->
  ?order_seed:int ->
  seed:int ->
  unit ->
  ('feed, 'act) t

(** Advance the feed and order Hawkes burst intensities independently. *)
val on_feed_exchange_event : ('feed, 'act) t -> t_exch:int -> ('feed, 'act) t
val on_order_exchange_event : ('feed, 'act) t -> t_exch:int -> ('feed, 'act) t
val on_exchange_event : ('feed, 'act) t -> t_exch:int -> ('feed, 'act) t

val feed_burst_intensity : ('feed, 'act) t -> float
val order_burst_intensity : ('feed, 'act) t -> float

val draw_feed_latency_ns : ('feed, 'act) t -> t_exch:int -> int
val draw_order_latency_ns : ('feed, 'act) t -> t_exch:int -> int

val schedule_feed : ('feed, 'act) t -> t_exch:int -> seq_exch:int -> 'feed -> ('feed, 'act) t * int
val next_feed_deliver_ns : ('feed, 'act) t -> int option
val pop_ready_feeds : ('feed, 'act) t -> up_to_obs_ns:int -> 'feed scheduled list * ('feed, 'act) t
val ack_feed_delivery : ('feed, 'act) t -> seq_exch:int -> ('feed, 'act) t
val last_delivered_seq_exch : ('feed, 'act) t -> int option
val max_delivered_seq_exch : ('feed, 'act) t -> int option
val next_due : ('feed, 'act) t -> up_to_ns:int -> next_due_kind

val schedule_action : ('feed, 'act) t -> t_exch:int -> t_obs:int -> last_seen_seq:int -> 'act -> ('feed, 'act) t * int
val schedule_action_from_ack : ('feed, 'act) t -> t_exch:int -> t_obs:int -> 'act -> ('feed, 'act) t * int
val next_action_deliver_ns : ('feed, 'act) t -> int option
val pop_ready_actions : ('feed, 'act) t -> up_to_exch_ns:int -> 'act scheduled list * ('feed, 'act) t

val authorize_action :
  ('feed, 'act) t ->
  engine_id:int ->
  Models.message scheduled ->
  lifecycle_status ->
  audit_entry * bool

val commit_action_audit :
  ('feed, 'act) t ->
  audit_entry ->
  applied_to_book:bool ->
  ('feed, 'act) t

val record_audit : ('feed, 'act) t -> audit_entry -> ('feed, 'act) t
val audit_log : ('feed, 'act) t -> audit_entry list
val full_audit_log : ('feed, 'act) t -> audit_entry list
val string_of_feed_view : feed_view -> string
val string_of_conflict : conflict_kind -> string
val write_audit_csv : string -> ('feed, 'act) t -> unit
