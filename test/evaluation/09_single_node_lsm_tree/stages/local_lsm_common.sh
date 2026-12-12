#!/usr/bin/env bash

eval09_set_array_from_config() {
  local target_name="$1"
  local var_name="$2"
  shift 2
  if declare -p "$var_name" >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$target_name" "$var_name"
  else
    eval "$target_name=(\"\$@\")"
  fi
}

eval09_require_config() {
  cloudlab_require_core_config
  cloudlab_require_array NOFDB_EVAL_NODES
  cloudlab_require_array NOFDB_EVAL_NODE_NAMES
  cloudlab_require_array NOFDB_EVAL_NODE_DATA_DEVICES
  cloudlab_require_array NOFDB_EVAL_NODE_DATA_BDFS
  cloudlab_require_array NOFDB_EVAL_NODE_SYSTEM_BDFS
  cloudlab_require_array NOFDB_EVAL09_METHODS
  cloudlab_require_array NOFDB_EVAL09_NODE_INDICES
  cloudlab_require_array NOFDB_EVAL09_SIZE_LABELS
  cloudlab_require_array NOFDB_EVAL09_TOTAL_KV_SIZE_BYTES
  cloudlab_require_array NOFDB_EVAL09_FIELD_LENGTHS
  cloudlab_require_array NOFDB_EVAL09_THREAD_SWEEP
}

eval09_mode() {
  cloudlab_scalar NOFDB_EVAL09_MODE smoke
}

eval09_scale() {
  case "$(eval09_mode)" in
    smoke)
      cloudlab_scalar NOFDB_EVAL09_SMOKE_SCALE 10000
      ;;
    formal)
      cloudlab_scalar NOFDB_EVAL09_FORMAL_SCALE 1000000
      ;;
    *)
      cloudlab_fail "unknown Evaluation 09 mode: $(eval09_mode)"
      ;;
  esac
}

eval09_methods() {
  local -a methods=()
  eval09_set_array_from_config methods NOFDB_EVAL09_METHODS \
    rocksdb_native rocksdb_ext4_spdk rocksdb_blobfs_spdk nofdb_local_owner local_spdk_bdev
  printf '%s\n' "${methods[@]}"
}

eval09_size_matrix() {
  local count i label total value
  count="${#NOFDB_EVAL09_SIZE_LABELS[@]}"
  [[ "$count" -eq "${#NOFDB_EVAL09_TOTAL_KV_SIZE_BYTES[@]}" ]] ||
    cloudlab_fail "Eval09 size labels and total KV sizes have different lengths"
  [[ "$count" -eq "${#NOFDB_EVAL09_FIELD_LENGTHS[@]}" ]] ||
    cloudlab_fail "Eval09 size labels and field lengths have different lengths"
  for ((i = 0; i < count; i++)); do
    label="${NOFDB_EVAL09_SIZE_LABELS[$i]}"
    total="${NOFDB_EVAL09_TOTAL_KV_SIZE_BYTES[$i]}"
    value="${NOFDB_EVAL09_FIELD_LENGTHS[$i]}"
    printf '%s\t%s\t%s\n' "$label" "$total" "$value"
  done
}

eval09_thread_points() {
  case "$(eval09_mode)" in
    smoke)
      printf '1\n'
      ;;
    formal)
      printf '%s\n' "${NOFDB_EVAL09_THREAD_SWEEP[@]}"
      ;;
    *)
      cloudlab_fail "unknown Evaluation 09 mode: $(eval09_mode)"
      ;;
  esac
}

eval09_size_points() {
  case "$(eval09_mode)" in
    smoke)
      eval09_size_matrix | head -n 1
      ;;
    formal)
      eval09_size_matrix
      ;;
    *)
      cloudlab_fail "unknown Evaluation 09 mode: $(eval09_mode)"
      ;;
  esac
}

eval09_spdk_runtime_seconds() {
  case "$(eval09_mode)" in
    smoke)
      cloudlab_scalar NOFDB_EVAL09_SPDK_SMOKE_RUNTIME_SECONDS 5
      ;;
    formal)
      cloudlab_scalar NOFDB_EVAL09_SPDK_FORMAL_RUNTIME_SECONDS 20
      ;;
    *)
      cloudlab_fail "unknown Evaluation 09 mode: $(eval09_mode)"
      ;;
  esac
}

eval09_node_indices() {
  local idx
  for idx in "${NOFDB_EVAL09_NODE_INDICES[@]}"; do
    [[ -n "$idx" ]] && printf '%s\n' "$idx"
  done
}

eval09_node_host_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODES[$idx]}"
}

eval09_node_name_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_NAMES[$idx]:-node$idx}"
}

eval09_node_data_device_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_DATA_DEVICES[$idx]}"
}

eval09_node_data_bdf_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_DATA_BDFS[$idx]}"
}

eval09_node_system_bdf_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_SYSTEM_BDFS[$idx]}"
}

eval09_remote_raw_root() {
  cloudlab_scalar NOFDB_EVAL09_REMOTE_RAW_ROOT \
    "$(cloudlab_scalar NOFDB_EVAL_DATA_ROOT "/users/${NOFDB_EVAL_USER}/data/nofdb_eval")/09_single_node_lsm_tree/raw"
}

eval09_remote_run_dir() {
  printf '%s/%s\n' "$(eval09_remote_raw_root)" "$NOFDB_EVAL_RUN_ID"
}
