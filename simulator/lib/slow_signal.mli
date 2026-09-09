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

(* Passive regime: market-making, earn spread passively *)
type passive_style =
  | AvellanedaStoikov of av_params
  | CarteaJaimungal of cj_params
  | ProprietaryModel of prop_params

(* Directional regime: take liquidity to reach a target position *)
type directional_style =
  | AlmgrenChriss of ac_params
  | Twap of twap_params
  | Vwap of vwap_params
  | Direct   (* immediate cross — emergency liquidation *)

type execution_policy =
  | Passive of passive_style
  | Directional of directional_style

val default_policy : execution_policy

(* Time-varying market signal — 64 bytes, lock-free IPC via Atomic *)
type t = {
  log_w         : float;
  half_width_log: float;
  variance      : float;
  timestamp_ns  : int64;
  abs           : float;   (* depth_norm: EWMA total resting volume across best levels *)
  oi_ref        : float;   (* bar-close order-imbalance reference *)
  oi_beta       : float;   (* weight on OI deviation in composite signal *)
  intercept_adj : float;   (* frozen bar-close intercept from slow model *)
}

val pack : t -> bytes
val unpack : bytes -> int -> t
val unpack_bigarray : (char, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t -> int -> t
