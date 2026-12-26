(** Command-line configuration parser for VMS simulator runner *)

type t = {
  data_path : string;
  verify_path : string option;
  strategy_cmd : string option;
  stride_index : int option;
  stride_count : int option;
  warmup_seconds : int;
  stride_out : string option;
  latency_us : int;
  feed_view : Latency_scheduler.feed_view;
  feed_latency_us : int;
  feed_latency_model : Latency_scheduler.latency_model option;
  order_latency_model : Latency_scheduler.latency_model option;
  wakeup_us : int;
  seed : int;
  audit_log : string option;
  audit_valid_messages : bool;
  commit_hash : string option;
  dataset_hash : string option;
  compute_hash : bool;
}

val parse : ?argv:string array -> unit -> t
