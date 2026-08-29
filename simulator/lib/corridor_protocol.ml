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
  { log_w; half_width_log; variance; timestamp_ns; policy = PassiveQuoting { max_pos = 1000; target_pos = 0 } }

let unpack_bigarray buf offset =
  let scratch = Bytes.create 32 in
  for i = 0 to 31 do
    Bytes.set scratch i buf.{offset + i}
  done;
  unpack scratch 0
