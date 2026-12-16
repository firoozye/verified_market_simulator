(** Abstract verified limit order book state. *)
type t

val empty : t

val safe_process_message : t -> Models.message -> t * Models.queue_position_delta * bool
(** Guarded total transition: validates [ValidMessage], [UniqueSide] preservation,
    and host-word overflow bounds before stepping the verified kernel. *)

val process_message : t -> Models.message -> t * Models.queue_position_delta
(** Total transition discarding the [accepted] boolean. *)

val process_message_unchecked : t -> Models.message -> t * Models.queue_position_delta
(** Unguarded transition: requires caller to ensure [ValidMessage], [UniqueSide],
    and [NoOverflow] invariants. *)

val process_message_raw : t -> Models.message -> t * Models.queue_position_delta
(** Deprecated alias for [process_message_unchecked]. *)

val process_initial_order : t -> Models.message -> t

val safe_initialize_from_orders :
  t -> asks:Models.order list -> bids:Models.order list -> (t, Models.order) result
(** Shared guarded snapshot initializer: validates positive price/size and
    routes every order through [safe_process_message], failing with [Error ord]
    on invalid records, duplicate IDs, or overflow. *)

val safe_initialize_from_messages : t -> Models.message list -> (t, Models.message) result
(** Guarded snapshot initializer from pre-tagged [Submit] messages. *)

val get_top_n_levels : t -> int -> int list
val get_next_queue_position : t -> int -> Models.side -> int
val check_valid_message : t -> Models.message -> bool
val check_valid_message_cheap : t -> Models.message -> bool

(** Allocation-free hot-path queries. *)
val best_bid : t -> int
val best_ask : t -> int
val best_bid_opt : t -> (int * int) option
val best_ask_opt : t -> (int * int) option
val level_volume : t -> Models.side -> int -> int
val order_position : t -> Models.side -> int -> Models.OrderId.t -> int
val level_rank : t -> Models.side -> int -> int -> int
val find_order : t -> Models.OrderId.t -> Models.order option
val mem_order : t -> Models.OrderId.t -> bool
val order_count : t -> int
val level_count : t -> Models.side -> int

(** Level & FIFO queue traversal without exposing internal map/tree types. *)
val iter_ask_levels_up_to : t -> max_price:int -> (price:int -> unit) -> unit
val iter_bid_levels_down_to : t -> min_price:int -> (price:int -> unit) -> unit
val iter_level_order_ids : t -> Models.side -> int -> (Models.OrderId.t -> unit) -> unit

(** Inspection helpers for differential tests. *)
val fold_levels :
  t ->
  Models.side ->
  (int -> int -> (int * int) list -> 'a -> 'a) ->
  'a ->
  'a

val equal_orders : t -> t -> bool
