#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${REPO_DIR}/_build_ablation"
mkdir -p "${BUILD_DIR}"

if [ -f "${BUILD_DIR}/bench_head.exe" ] && [ "${FORCE:-0}" != "1" ]; then
  echo "HEAD executable ${BUILD_DIR}/bench_head.exe already exists, skipping build (use FORCE=1 to rebuild)."
else
  echo "=== Building HEAD ablation benchmark executable ==="
  (
    cd "${REPO_DIR}"
    dune build simulator/bench/bench_ablation_head.exe
    cp -f _build/default/simulator/bench/bench_ablation_head.exe "${BUILD_DIR}/bench_head.exe"
  )
  echo "Built ${BUILD_DIR}/bench_head.exe successfully."
fi

# Template for historical runner (Rows 1, 2, 3a, 3b)
RUNNER_ML_TEMPLATE='open Models
open Simulator_lib

let get64 buf off =
  let b = Bytes.create 8 in
  for i = 0 to 7 do Bytes.set b i buf.{off + i} done;
  Int64.to_int (Bytes.get_int64_le b 0)
let get32 buf off =
  let b = Bytes.create 4 in
  for i = 0 to 3 do Bytes.set b i buf.{off + i} done;
  Int32.to_int (Bytes.get_int32_le b 0)
let u8 buf off = Char.code buf.{off}
let i8 buf off = let b = Char.code buf.{off} in if b > 127 then b - 256 else b

let decode_dataset path =
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let off = ref 13 in
  let read_init n dir =
    let acc = ref [] in
    let na = get32 buf !off in off := !off + 4;
    ignore n;
    for _ = 1 to na do
      let id = get64 buf !off and sz = get64 buf (!off + 8) and price = get64 buf (!off + 16) in
      acc := { event_type = Submit; direction = dir; time_ns = 0; order = { id; size = sz; price } } :: !acc;
      off := !off + 24
    done; List.rev !acc in
  let init = read_init () Sell @ read_init () Buy in
  let start = !off in
  let n = (size - start) / 34 in
  let t0 = Unix.gettimeofday () and c0 = Sys.time () in
  let msgs = Array.init n (fun k ->
    let c = start + k * 34 in
    { event_type = event_type_of_int (u8 buf c); direction = side_of_int (i8 buf (c + 1));
      time_ns = get64 buf (c + 2);
      order = { id = get64 buf (c + 10); size = get64 buf (c + 18); price = get64 buf (c + 26) } }) in
  let c1 = Sys.time () and t1 = Unix.gettimeofday () in
  (init, msgs, n, c1 -. c0, t1 -. t0)

let update_delta_hash h (d : Models.queue_position_delta) =
  let side_int = match d.side with Buy -> 1 | Sell -> 2 in
  let v = Int64.of_int (d.price * 1000003 + d.delta * 1009 + d.start_queue_position * 37 + side_int) in
  Int64.add (Int64.mul h 6364136223846793005L) v

let () =
  let path = ref "" in
  let variant = ref "hist" in
  let check_parity = ref false in
  let i = ref 1 in
  while !i < Array.length Sys.argv do
    if Sys.argv.(!i) = "--variant" && !i + 1 < Array.length Sys.argv then begin
      variant := Sys.argv.(!i + 1);
      incr i; incr i
    end else if Sys.argv.(!i) = "--data" && !i + 1 < Array.length Sys.argv then begin
      path := Sys.argv.(!i + 1);
      incr i; incr i
    end else if Sys.argv.(!i) = "--check-parity" || Sys.argv.(!i) = "--parity" then begin
      check_parity := true;
      incr i
    end else if not (String.starts_with ~prefix:"-" Sys.argv.(!i)) && !path = "" then begin
      path := Sys.argv.(!i);
      incr i
    end else incr i
  done;
  if !path = "" then begin Printf.eprintf "Usage: %s <dataset.bin> [--variant <name>]\n" Sys.argv.(0); exit 1 end;
  let (init, msgs, n, decode_cpu, decode_wall) = decode_dataset !path in
  Printf.printf "DECODE: cpu %.3fs | wall %.3fs | %d messages\n%!" decode_cpu decode_wall n;
  if !check_parity then begin
    let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
    let dhash = ref 0L in
    let b = Array.fold_left (fun b m ->
      let (next_b, d) = Market_book.process_message b m in
      dhash := update_delta_hash !dhash d;
      next_b
    ) b0 msgs in
    let orders_count = Market_book.OrderMap.cardinal b.orders in
    Printf.printf "PARITY: %s (variant=%s orders=%d delta_hash=%016Lx)\n%!"
      "DONE" !variant orders_count !dhash
  end else begin
    Gc.full_major ();
    let st0 = Gc.stat () in
    let w0 = Gc.minor_words () and t0 = Unix.gettimeofday () and c0 = Sys.time () in
    let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
    let _ = Array.fold_left (fun b m -> fst (Market_book.process_message b m)) b0 msgs in
    let c1 = Sys.time () and t1 = Unix.gettimeofday () and w1 = Gc.minor_words () in
    let st1 = Gc.stat () in
    let user_cpu = c1 -. c0 in
    let wall = t1 -. t0 in
    let msg_sec = float n /. user_cpu in
    let words_msg = (w1 -. w0) /. float n in
    let major_gcs = st1.major_collections - st0.major_collections in
    Printf.printf "RUN: variant=%-4s cpu=%7.4fs wall=%7.4fs throughput=%8.0f msg/s words/msg=%5.1f major_gcs=%d\n%!"
      !variant user_cpu wall msg_sec words_msg major_gcs
  end
'

# Template for Row 6 (35c2dc2) which uses Int64 models
RUNNER_ML_ROW6='open Simulator_lib.Models
open Simulator_lib

let get64 buf off =
  let b = Bytes.create 8 in
  for i = 0 to 7 do Bytes.set b i buf.{off + i} done;
  Bytes.get_int64_le b 0
let get32 buf off =
  let b = Bytes.create 4 in
  for i = 0 to 3 do Bytes.set b i buf.{off + i} done;
  Int32.to_int (Bytes.get_int32_le b 0)
let u8 buf off = Char.code buf.{off}
let i8 buf off = let b = Char.code buf.{off} in if b > 127 then b - 256 else b

let decode_dataset path =
  let fd = Unix.openfile path [Unix.O_RDONLY] 0 in
  let size = (Unix.fstat fd).Unix.st_size in
  let buf = Bigarray.array1_of_genarray (Unix.map_file fd Bigarray.char Bigarray.c_layout false [|size|]) in
  let off = ref 13 in
  let read_init n dir =
    let acc = ref [] in
    let na = get32 buf !off in off := !off + 4;
    ignore n;
    for _ = 1 to na do
      let id = get64 buf !off and sz = get64 buf (!off + 8) and price = get64 buf (!off + 16) in
      acc := { event_type = Submit; direction = dir; time_ns = 0L; order = { id; size = sz; price } } :: !acc;
      off := !off + 24
    done; List.rev !acc in
  let init = read_init () Sell @ read_init () Buy in
  let start = !off in
  let n = (size - start) / 34 in
  let t0 = Unix.gettimeofday () and c0 = Sys.time () in
  let msgs = Array.init n (fun k ->
    let c = start + k * 34 in
    { event_type = event_type_of_int (u8 buf c); direction = side_of_int (i8 buf (c + 1));
      time_ns = get64 buf (c + 2);
      order = { id = get64 buf (c + 10); size = get64 buf (c + 18); price = get64 buf (c + 26) } }) in
  let c1 = Sys.time () and t1 = Unix.gettimeofday () in
  (init, msgs, n, c1 -. c0, t1 -. t0)

let () =
  let path = ref "" in
  let variant = ref "row6" in
  let i = ref 1 in
  while !i < Array.length Sys.argv do
    if Sys.argv.(!i) = "--variant" && !i + 1 < Array.length Sys.argv then begin
      variant := Sys.argv.(!i + 1);
      incr i; incr i
    end else if Sys.argv.(!i) = "--data" && !i + 1 < Array.length Sys.argv then begin
      path := Sys.argv.(!i + 1);
      incr i; incr i
    end else if not (String.starts_with ~prefix:"-" Sys.argv.(!i)) && !path = "" then begin
      path := Sys.argv.(!i);
      incr i
    end else incr i
  done;
  if !path = "" then begin Printf.eprintf "Usage: %s <dataset.bin> [--variant <name>]\n" Sys.argv.(0); exit 1 end;
  let (init, msgs, n, decode_cpu, decode_wall) = decode_dataset !path in
  Printf.printf "DECODE: cpu %.3fs | wall %.3fs | %d messages\n%!" decode_cpu decode_wall n;
  Gc.full_major ();
  let st0 = Gc.stat () in
  let w0 = Gc.minor_words () and t0 = Unix.gettimeofday () and c0 = Sys.time () in
  let b0 = List.fold_left Market_book.process_initial_order Market_book.empty init in
  let _ = Array.fold_left (fun b m -> fst (Market_book.process_message b m)) b0 msgs in
  let c1 = Sys.time () and t1 = Unix.gettimeofday () and w1 = Gc.minor_words () in
  let st1 = Gc.stat () in
  let user_cpu = c1 -. c0 in
  let wall = t1 -. t0 in
  let msg_sec = float n /. user_cpu in
  let words_msg = (w1 -. w0) /. float n in
  let major_gcs = st1.major_collections - st0.major_collections in
  Printf.printf "RUN: variant=%-4s cpu=%7.4fs wall=%7.4fs throughput=%8.0f msg/s words/msg=%5.1f major_gcs=%d\n%!"
    !variant user_cpu wall msg_sec words_msg major_gcs
'

build_variant() {
  local row_name="$1"
  local commit="$2"
  local runner_code="$3"
  local wt_dir="/tmp/vms_build_${row_name}_$$"

  if [ -f "${BUILD_DIR}/${row_name}.exe" ] && [ "${FORCE:-0}" != "1" ]; then
    echo "Binary ${BUILD_DIR}/${row_name}.exe already exists, skipping build (use FORCE=1 to rebuild)."
    return 0
  fi

  echo "=== Building ${row_name} from commit ${commit} ==="
  rm -rf "${wt_dir}"
  git worktree add --detach "${wt_dir}" "${commit}"
  (
    cd "${wt_dir}"
    printf "%s" "${runner_code}" > simulator/bin/bench_runner.ml
    echo '(executable (name bench_runner) (libraries unix bigarray yojson simulator_lib))' >> simulator/bin/dune
    dune build simulator/bin/bench_runner.exe
    cp -f _build/default/simulator/bin/bench_runner.exe "${BUILD_DIR}/${row_name}.exe"
  )
  git worktree remove --force "${wt_dir}"
  echo "Built ${BUILD_DIR}/${row_name}.exe successfully."
}

build_variant "row1" "ac1c330" "${RUNNER_ML_TEMPLATE}"
build_variant "row2" "8afcb02" "${RUNNER_ML_TEMPLATE}"
build_variant "row3a" "1f00a5b" "${RUNNER_ML_TEMPLATE}"
build_variant "row3b" "7384e74" "${RUNNER_ML_TEMPLATE}"
build_variant "row6" "35c2dc2" "${RUNNER_ML_ROW6}"

echo "=== All ablation binaries built successfully in ${BUILD_DIR} ==="
ls -lh "${BUILD_DIR}"
