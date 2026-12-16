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

type passive_style =
  | AvellanedaStoikov of av_params
  | CarteaJaimungal of cj_params
  | ProprietaryModel of prop_params

type directional_style =
  | AlmgrenChriss of ac_params
  | Twap of twap_params
  | Vwap of vwap_params
  | Direct

type execution_policy =
  | Passive of passive_style
  | Directional of directional_style

let default_policy = Passive (AvellanedaStoikov { max_pos = 1000; target_pos = 0 })

type t = {
  log_w         : float;
  half_width_log: float;
  variance      : float;
  timestamp_ns  : int64;
  abs           : float;
  oi_ref        : float;
  oi_beta       : float;
  intercept_adj : float;
}

(* Binary layout (64 bytes):
   0-7:   log_w
   8-15:  half_width_log
   16-23: variance
   24-31: timestamp_ns
   32-39: abs
   40-47: oi_ref
   48-55: oi_beta
   56-63: intercept_adj *)
let pack t =
  let buf = Bytes.create 64 in
  Bytes.set_int64_le buf 0  (Int64.bits_of_float t.log_w);
  Bytes.set_int64_le buf 8  (Int64.bits_of_float t.half_width_log);
  Bytes.set_int64_le buf 16 (Int64.bits_of_float t.variance);
  Bytes.set_int64_le buf 24 t.timestamp_ns;
  Bytes.set_int64_le buf 32 (Int64.bits_of_float t.abs);
  Bytes.set_int64_le buf 40 (Int64.bits_of_float t.oi_ref);
  Bytes.set_int64_le buf 48 (Int64.bits_of_float t.oi_beta);
  Bytes.set_int64_le buf 56 (Int64.bits_of_float t.intercept_adj);
  buf

let unpack buf offset =
  let log_w         = Int64.float_of_bits (Bytes.get_int64_le buf (offset +  0)) in
  let half_width_log= Int64.float_of_bits (Bytes.get_int64_le buf (offset +  8)) in
  let variance      = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 16)) in
  let timestamp_ns  = Bytes.get_int64_le buf (offset + 24) in
  let abs           = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 32)) in
  let oi_ref        = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 40)) in
  let oi_beta       = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 48)) in
  let intercept_adj = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 56)) in
  { log_w; half_width_log; variance; timestamp_ns; abs; oi_ref; oi_beta; intercept_adj }

let unpack_bigarray buf offset =
  let scratch = Bytes.create 64 in
  for i = 0 to 63 do
    Bytes.set scratch i buf.{offset + i}
  done;
  unpack scratch 0
