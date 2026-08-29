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

let pack t =
  let buf = Bytes.create 48 in
  Bytes.set_int64_le buf 0 (Int64.bits_of_float t.log_w);
  Bytes.set_int64_le buf 8 (Int64.bits_of_float t.half_width_log);
  Bytes.set_int64_le buf 16 (Int64.bits_of_float t.variance);
  Bytes.set_int64_le buf 24 t.timestamp_ns;
  let (tag, p_int, p_float) =
    match t.policy with
    | AvellanedaStoikov p -> (0, p.max_pos, float_of_int p.target_pos)
    | CarteaJaimungal p -> (1, p.max_pos, p.phi)
    | AlmgrenChriss p -> (2, p.target_qty, p.risk_aversion)
    | Twap p -> (3, p.target_qty, float_of_int p.steps)
    | Vwap p -> (4, p.target_qty, float_of_int p.steps)
    | DirectLiquidation -> (5, 0, 0.0)
    | ProprietaryModel p -> (6, p.max_pos, p.urgency)
  in
  Bytes.set_int32_le buf 32 (Int32.of_int tag);
  Bytes.set_int32_le buf 36 (Int32.of_int p_int);
  Bytes.set_int64_le buf 40 (Int64.bits_of_float p_float);
  buf

let unpack buf offset =
  let log_w = Int64.float_of_bits (Bytes.get_int64_le buf offset) in
  let half_width_log = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 8)) in
  let variance = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 16)) in
  let timestamp_ns = Bytes.get_int64_le buf (offset + 24) in
  let tag = Int32.to_int (Bytes.get_int32_le buf (offset + 32)) in
  let p_int = Int32.to_int (Bytes.get_int32_le buf (offset + 36)) in
  let p_float = Int64.float_of_bits (Bytes.get_int64_le buf (offset + 40)) in
  let policy =
    match tag with
    | 0 -> AvellanedaStoikov { max_pos = p_int; target_pos = int_of_float p_float }
    | 1 -> CarteaJaimungal { max_pos = p_int; phi = p_float; alpha = 0.0 }
    | 2 -> AlmgrenChriss { target_qty = p_int; end_time_ns = 57_600_000_000_000; risk_aversion = p_float }
    | 3 -> Twap { target_qty = p_int; steps = int_of_float p_float; end_time_ns = 57_600_000_000_000 }
    | 4 -> Vwap { target_qty = p_int; steps = int_of_float p_float; end_time_ns = 57_600_000_000_000; volume_curve = [] }
    | 5 -> DirectLiquidation
    | 6 -> ProprietaryModel { max_pos = p_int; urgency = p_float }
    | _ -> AvellanedaStoikov { max_pos = 1000; target_pos = 0 }
  in
  { log_w; half_width_log; variance; timestamp_ns; policy }

let unpack_bigarray buf offset =
  let scratch = Bytes.create 48 in
  for i = 0 to 47 do
    Bytes.set scratch i buf.{offset + i}
  done;
  unpack scratch 0
