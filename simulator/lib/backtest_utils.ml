let calculate_stride_bounds first_time last_time stride_idx stride_cnt warmup_seconds =
  let first_time = Int64.of_int first_time in
  let last_time = Int64.of_int last_time in
  let stride_cnt = Int64.of_int stride_cnt in
  let stride_idx = Int64.of_int stride_idx in
  let total_dur = Int64.sub last_time first_time in
  let stride_len = Int64.div total_dur stride_cnt in
  let start_t = Int64.add first_time (Int64.mul (Int64.sub stride_idx Int64.one) stride_len) in
  let end_t = Int64.add start_t stride_len in
  let warmup_t = Int64.sub start_t (Int64.mul (Int64.of_int warmup_seconds) 1_000_000_000L) in
  (Int64.to_int warmup_t, Int64.to_int start_t, Int64.to_int end_t)

let pack_state_bin event_type_int direction_int time_ns id size price best_bid best_bid_vol best_ask best_ask_vol position pnl =
  let buf = Bytes.create 82 in
  Bytes.set_uint8 buf 0 event_type_int;
  Bytes.set_int8 buf 1 direction_int;
  Bytes.set_int64_le buf 2 (Int64.of_int time_ns);
  Bytes.set_int64_le buf 10 (Int64.of_int id);
  Bytes.set_int64_le buf 18 (Int64.of_int size);
  Bytes.set_int64_le buf 26 (Int64.of_int price);
  Bytes.set_int64_le buf 34 (Int64.of_int best_bid);
  Bytes.set_int64_le buf 42 (Int64.of_int best_bid_vol);
  Bytes.set_int64_le buf 50 (Int64.of_int best_ask);
  Bytes.set_int64_le buf 58 (Int64.of_int best_ask_vol);
  Bytes.set_int64_le buf 66 (Int64.of_int position);
  Bytes.set_int64_le buf 74 (Int64.of_int pnl);
  buf

let pack_fill_bin is_fully_filled order_id filled_size price =
  let buf = Bytes.create 25 in
  Bytes.set_uint8 buf 0 (if is_fully_filled then 1 else 0);
  Bytes.set_int64_le buf 1 (Int64.of_int order_id);
  Bytes.set_int64_le buf 9 (Int64.of_int filled_size);
  Bytes.set_int64_le buf 17 (Int64.of_int price);
  buf
