type inventory_policy = {
  max_pos : int;
  target_pos : int;
}

type twap_policy = {
  end_time_ns : int;
  target_qty : int;
}

type execution_policy =
  | PassiveQuoting of inventory_policy
  | TwapSlicing of twap_policy
  | DirectLiquidation

type t = {
  log_w : float;
  half_width_log : float;
  variance : float;
  timestamp_ns : int64;
  policy : execution_policy;
}

(* Serializes target_corridor into a 32-byte binary buffer *)
val pack : t -> bytes

(* Deserializes a target_corridor from a binary string or buffer at the given offset *)
val unpack : bytes -> int -> t

(* Deserializes from a bigarray character buffer (mmap compliant) *)
val unpack_bigarray : (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t -> int -> t
