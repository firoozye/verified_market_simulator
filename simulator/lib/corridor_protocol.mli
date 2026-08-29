type av_params = {
  max_pos : int;
  target_pos : int;
}

type ac_params = {
  target_qty : int;
  end_time_ns : int;
  risk_aversion : float;
}

type cj_params = {
  max_pos : int;
  phi : float;
  alpha : float;
}

type twap_params = {
  target_qty : int;
  end_time_ns : int;
  steps : int;
}

type vwap_params = {
  target_qty : int;
  end_time_ns : int;
  steps : int;
  volume_curve : float list;
}

type prop_params = {
  max_pos : int;
  urgency : float;
}

type execution_policy =
  | AvellanedaStoikov of av_params
  | CarteaJaimungal of cj_params
  | AlmgrenChriss of ac_params
  | Twap of twap_params
  | Vwap of vwap_params
  | DirectLiquidation
  | ProprietaryModel of prop_params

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
