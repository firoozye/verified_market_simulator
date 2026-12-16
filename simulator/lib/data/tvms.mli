(** TVMS (The Verified Market Simulator) Dense Binary Format Codec.
    
    Provides zero-allocation, mmap-backed decoding and serialization helpers
    for the TVMS v1 binary feed format. *)

type buffer = (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t

type header = {
  version : int;
  epoch_sec : int;
  num_asks : int;
  num_bids : int;
  initial_offset : int; (** byte offset where the message stream begins *)
  num_messages : int;   (** total number of 34-byte message records *)
}

(** Header and record size constants *)
val magic : string
val fixed_header_size : int
val ask_bid_record_size : int
val message_size : int

(** Primitive zero-allocation little-endian decoders *)
val get_u8 : buffer -> int -> int
val get_i8 : buffer -> int -> int
val get_u32 : buffer -> int -> int
val get_i64 : buffer -> int -> int

(** Memory mapping utilities *)
val mmap_file : string -> Unix.file_descr * int * buffer
val close_mmap : Unix.file_descr -> unit

(** Parse and validate the TVMS header from a buffer *)
val read_header : buffer -> int -> header

(** Decode initial resting orders as Submit messages (asks first with Sell, bids with Buy) *)
val read_initial_orders : buffer -> header -> Models.message list

(** Decode initial resting orders as separate ask and bid order lists *)
val read_initial_order_lists : buffer -> header -> Models.order list * Models.order list

(** Read a single 34-byte message at the specified byte offset *)
val read_message_at : buffer -> int -> Models.message

(** Extract the time_ns field of a message without decoding other fields (e.g. for binary search) *)
val get_message_time_ns : buffer -> int -> int

(** Iterate over messages in the stream *)
val iter_messages :
  ?start_idx:int -> ?end_idx:int -> buffer -> header -> (Models.message -> unit) -> unit

(** Decode an entire dataset into memory for benchmarking.
    Returns: (initial_orders, messages_array, count, cpu_time, wall_time) *)
val decode_dataset :
  string -> Models.message list * Models.message array * int * float * float
