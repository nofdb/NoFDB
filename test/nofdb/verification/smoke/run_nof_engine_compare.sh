#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/config.cloudlab"

RUN_ID="${1:-$(date +%Y%m%d_%H%M%S_nof_engine)}"
DURATION_SECONDS="${NOFDB_NOF_ENGINE_DURATION_SECONDS:-20}"
IO_SIZES=(${NOFDB_NOF_ENGINE_SIZES:-4096 8192})
IO_PATTERNS=(${NOFDB_NOF_ENGINE_PATTERNS:-write read})
QUEUE_DEPTHS=(${NOFDB_NOF_ENGINE_QUEUE_DEPTHS:-1 2 4 8})
CORE_MASKS=(${NOFDB_NOF_ENGINE_CORE_MASKS:-0x4})
HUGEMEM_MB="${NOFDB_NOF_ENGINE_HUGEMEM_MB:-1024}"
NVME_IO_QUEUE_SIZE="${NOFDB_NOF_ENGINE_NVME_IO_QUEUE_SIZE:-128}"
NQN_BASE="${NOFDB_SMOKE_NQN_BASE:-nqn.2024-12.io.spdk}"
NVMF_PORT="${NOFDB_SMOKE_NVMF_PORT:-4420}"
SHM_ID_START="${NOFDB_NOF_ENGINE_SHM_ID_START:-201}"
OUT_ROOT="${NOFDB_NOF_ENGINE_OUTPUT_ROOT:-${NOFDB_EVAL_OUTPUT_ROOT}/nofdb_nof_engine}"
OUT_DIR="$OUT_ROOT/$RUN_ID"
LOG_DIR="$OUT_DIR/logs"
RESUME="${NOFDB_NOF_ENGINE_RESUME:-0}"

if [[ "${#NOFDB_EVAL_SERVER_IPS[@]}" -ne 3 ]]; then
  echo "expected exactly 3 NoF target IPs, got ${#NOFDB_EVAL_SERVER_IPS[@]}" >&2
  exit 2
fi

source "$NOFDB_EVAL_SPDK_COMMON_SH"
SPDK_LD_PATH="$(nofdb_spdk_ld_library_path "$NOFDB_EVAL_SPDK_ROOT")"
RAW_PERF="$NOFDB_EVAL_SPDK_ROOT/build/bin/spdk_nvme_perf"
PREPARED_TEST="$NOFDB_EVAL_REMOTE_REPO/build/deps/rocksdb-nofdb-nof-tests/nof_submit_check_client_test"

[[ -x "$RAW_PERF" ]] || { echo "missing spdk_nvme_perf: $RAW_PERF" >&2; exit 3; }
[[ -x "$PREPARED_TEST" ]] || { echo "missing nof_submit_check_client_test: $PREPARED_TEST" >&2; exit 4; }

mkdir -p "$LOG_DIR"

COMMANDS_CSV="$OUT_DIR/commands.csv"
STATUS_CSV="$OUT_DIR/status.csv"
META_FILE="$OUT_DIR/run.meta"

cat >"$META_FILE" <<META
run_id=$RUN_ID
duration_seconds=$DURATION_SECONDS
client_host=$(hostname -f 2>/dev/null || hostname)
core_masks=${CORE_MASKS[*]}
hugemem_mb=$HUGEMEM_MB
nvme_io_queue_size=$NVME_IO_QUEUE_SIZE
target_0_ip=${NOFDB_EVAL_SERVER_IPS[0]}
target_1_ip=${NOFDB_EVAL_SERVER_IPS[1]}
target_2_ip=${NOFDB_EVAL_SERVER_IPS[2]}
nqn_base=$NQN_BASE
nvmf_port=$NVMF_PORT
raw_perf=$RAW_PERF
prepared_submit_check_test=$PREPARED_TEST
META

if [[ "$RESUME" == "1" && -f "$COMMANDS_CSV" && -f "$STATUS_CSV" ]]; then
  echo "[nof-engine] resume existing results: $OUT_DIR"
else
  printf 'case_id,group,pattern,io_size,queue_depth,core_mask,shm_id,log_file,command\n' >"$COMMANDS_CSV"
  printf 'case_id,group,pattern,io_size,queue_depth,core_mask,shm_id,status,seconds\n' >"$STATUS_CSV"
fi

case_index=0

q() {
  printf '%q' "$1"
}

transport_arg() {
  local idx="$1"
  local ip="${NOFDB_EVAL_SERVER_IPS[$idx]}"
  printf 'trtype:RDMA adrfam:IPv4 traddr:%s trsvcid:%s subnqn:%s:%s' \
    "$ip" "$NVMF_PORT" "$NQN_BASE" "$idx"
}

run_spdk_case() {
  local case_id="$1"
  local group="$2"
  local pattern="$3"
  local io_size="$4"
  local qd="$5"
  local core_mask="$6"
  local shm_id="$7"
  local log_file="$8"
  shift 8

  local start end rc
  start="$(date +%s)"
  set +e
  sudo env LD_LIBRARY_PATH="$SPDK_LD_PATH" timeout --kill-after=5s \
    "$((DURATION_SECONDS + 120))s" \
    bash -c 'ulimit -l unlimited; exec "$@"' spdk-run "$@" \
    >"$log_file" 2>&1
  rc="$?"
  set -e
  end="$(date +%s)"
  if [[ "$rc" -eq 0 ]]; then
    printf '%s,%s,%s,%s,%s,%s,%s,ok,%s\n' \
      "$case_id" "$group" "$pattern" "$io_size" "$qd" "$core_mask" "$shm_id" "$((end - start))" >>"$STATUS_CSV"
  else
    printf '%s,%s,%s,%s,%s,%s,%s,failed_%s,%s\n' \
      "$case_id" "$group" "$pattern" "$io_size" "$qd" "$core_mask" "$shm_id" "$rc" "$((end - start))" >>"$STATUS_CSV"
  fi
  return "$rc"
}

record_command() {
  local case_id="$1"
  local group="$2"
  local pattern="$3"
  local io_size="$4"
  local qd="$5"
  local core_mask="$6"
  local shm_id="$7"
  local log_file="$8"
  shift 8
  local rendered=""
  local arg
  for arg in "$@"; do
    if [[ -n "$rendered" ]]; then
      rendered+=" "
    fi
    rendered+="$(q "$arg")"
  done
  printf '%s,%s,%s,%s,%s,%s,%s,%s,"%s"\n' \
    "$case_id" "$group" "$pattern" "$io_size" "$qd" "$core_mask" "$shm_id" "$log_file" "$rendered" >>"$COMMANDS_CSV"
}

run_case() {
  local group="$1"
  local pattern="$2"
  local io_size="$3"
  local qd="$4"
  local core_mask="$5"
  shift 5

  local shm_id="$((SHM_ID_START + case_index))"
  local case_id
  local core_label="${core_mask//[^[:alnum:]]/_}"
  case_id="$(printf '%03d_%s_%s_%s_qd%s_core%s' "$case_index" "$group" "$pattern" "$io_size" "$qd" "$core_label")"
  local log_file="$LOG_DIR/$case_id.log"
  if [[ "$RESUME" == "1" ]] && grep -q "^$case_id,$group,$pattern,$io_size,$qd,$core_mask,.*ok," "$STATUS_CSV"; then
    echo "[nof-engine] skip $case_id"
    case_index="$((case_index + 1))"
    return 0
  fi
  local -a cmd=(
    -q "$qd"
    -o "$io_size"
    -w "$pattern"
    -t "$DURATION_SECONDS"
    -P 1
    --io-queue-size "$NVME_IO_QUEUE_SIZE"
    -s "$HUGEMEM_MB"
    -i "$shm_id"
    -c "$core_mask"
    -L
  )
  cmd+=("$@")

  echo "[nof-engine] start $case_id"
  if [[ "$group" == prepared_replicated ]]; then
    cmd=("$PREPARED_TEST" "${cmd[@]}")
  else
    cmd=("$RAW_PERF" "${cmd[@]}")
  fi
  record_command "$case_id" "$group" "$pattern" "$io_size" "$qd" "$core_mask" "$shm_id" "$log_file" "${cmd[@]}"
  run_spdk_case "$case_id" "$group" "$pattern" "$io_size" "$qd" "$core_mask" "$shm_id" "$log_file" "${cmd[@]}"
  echo "[nof-engine] done $case_id"
  case_index="$((case_index + 1))"
}

groups_for_case() {
  local -n out_groups="$1"
  out_groups=(raw_local raw_remote1 raw_remote2 prepared_replicated)
  if [[ -n "${NOFDB_NOF_ENGINE_GROUPS:-}" ]]; then
    out_groups=($NOFDB_NOF_ENGINE_GROUPS)
    return
  fi
}

declare -a BENCH_GROUPS
groups_for_case BENCH_GROUPS

for io_size in "${IO_SIZES[@]}"; do
  for pattern in "${IO_PATTERNS[@]}"; do
    for qd in "${QUEUE_DEPTHS[@]}"; do
      for core_mask in "${CORE_MASKS[@]}"; do
        for group in "${BENCH_GROUPS[@]}"; do
          case "$group" in
            raw_local)
              run_case "$group" "$pattern" "$io_size" "$qd" "$core_mask" \
                -r "$(transport_arg 0)"
              ;;
            raw_remote1)
              run_case "$group" "$pattern" "$io_size" "$qd" "$core_mask" \
                -r "$(transport_arg 1)"
              ;;
            raw_remote2)
              run_case "$group" "$pattern" "$io_size" "$qd" "$core_mask" \
                -r "$(transport_arg 2)"
              ;;
            raw_parallel)
              run_case "$group" "$pattern" "$io_size" "$qd" "$core_mask" \
                -r "$(transport_arg 0)" \
                -r "$(transport_arg 1)" \
                -r "$(transport_arg 2)"
              ;;
            prepared_replicated)
              run_case "$group" "$pattern" "$io_size" "$qd" "$core_mask"
              ;;
            *)
              echo "unknown group: $group" >&2
              exit 5
              ;;
          esac
        done
      done
    done
  done
done

echo "[nof-engine] results: $OUT_DIR"
