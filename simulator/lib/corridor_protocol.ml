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

type execution_policy =
  | AvellanedaStoikov of av_params
  | CarteaJaimungal of cj_params
  | AlmgrenChriss of ac_params
  | Twap of twap_params
  | Vwap of vwap_params
  | DirectLiquidation

type t = {
  log_w : float;
  half_width_log : float;
  variance : float;
  timestamp_ns : int64;
  policy : execution_policy;
}

let pack t =
  let buf = Bytes.create 32 in
  Bytes.set_int64_le buf 0 (Int64.bits_of_float t.log_w);
  Bytes.set_int64_le buf 8 (Int64.bits_of_float t.half_width_log);
  Bytes.set_int64_le buf 16 (Int64.bits_of_float t.variance);
  Bytes.set_int64_le buf 24 t.timestamp_ns;
  buf

let unpack buf offset =
  let log_w = Int64.float_of_bits (Bytes.get_int64_le buf offset) in
  let half_width_log = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 8)) in
  let variance = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 16)) in
  let timestamp_ns = Bytes.get_int64_le buf (offset + 24) in
  { log_w; half_width_log; variance; timestamp_ns; policy = AvellanedaStoikov { max_pos = 1000; target_pos = 0 } }

let unpack_bigarray buf offset =
  let scratch = Bytes.create 32 in
  for i = 0 to 31 do
    Bytes.set scratch i buf.{offset + i}
  done;
  unpack scratch 0
