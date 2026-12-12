#!/usr/bin/env bash

eval11_require_config() {
  cloudlab_require_core_config
  cloudlab_require_array NOFDB_EVAL_NODES
  cloudlab_require_array NOFDB_EVAL_NODE_NAMES
  cloudlab_require_array NOFDB_EVAL_NODE_DATA_DEVICES
  cloudlab_require_array NOFDB_EVAL_NODE_DATA_BDFS
  cloudlab_require_array NOFDB_EVAL_NODE_SYSTEM_BDFS
  cloudlab_require_array NOFDB_EVAL11_RECORD_COUNTS
}

eval11_record_counts() {
  printf '%s\n' "${NOFDB_EVAL11_RECORD_COUNTS[@]}"
}

eval11_nofdb_node_index() {
  cloudlab_scalar NOFDB_EVAL11_NOFDB_NODE_INDEX 2
}

eval11_ext4_node_index() {
  cloudlab_scalar NOFDB_EVAL11_ROCKSDB_EXT4_NODE_INDEX 0
}

eval11_blobfs_node_index() {
  cloudlab_scalar NOFDB_EVAL11_ROCKSDB_BLOBFS_NODE_INDEX 1
}

eval11_method_node_index() {
  case "$1" in
    rocksdb_ext4)
      eval11_ext4_node_index
      ;;
    rocksdb_blobfs)
      eval11_blobfs_node_index
      ;;
    nofdb)
      eval11_nofdb_node_index
      ;;
    *)
      cloudlab_fail "unknown Eval11 method: $1"
      ;;
  esac
}

eval11_methods() {
  printf '%s\n' rocksdb_ext4 rocksdb_blobfs nofdb
}

eval11_method_skip_enabled() {
  case "$1" in
    rocksdb_ext4)
      cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL11_SKIP_ROCKSDB_EXT4 0)"
      ;;
    rocksdb_blobfs)
      cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL11_SKIP_ROCKSDB_BLOBFS 0)"
      ;;
    nofdb)
      cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL11_SKIP_NOFDB 0)"
      ;;
    *)
      return 1
      ;;
  esac
}

eval11_unique_node_indices() {
  local seen=" " method idx
  while IFS= read -r method; do
    [[ -n "$method" ]] || continue
    idx="$(eval11_method_node_index "$method")"
    if [[ "$seen" != *" $idx "* ]]; then
      seen="${seen}${idx} "
      printf '%s\n' "$idx"
    fi
  done < <(eval11_methods)
}

eval11_node_host_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODES[$idx]}"
}

eval11_node_name_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_NAMES[$idx]:-node$idx}"
}

eval11_node_data_device_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_DATA_DEVICES[$idx]}"
}

eval11_node_data_bdf_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_DATA_BDFS[$idx]}"
}

eval11_node_system_bdf_by_index() {
  local idx="$1"
  printf '%s\n' "${NOFDB_EVAL_NODE_SYSTEM_BDFS[$idx]}"
}

eval11_remote_raw_root() {
  cloudlab_scalar NOFDB_EVAL11_REMOTE_RAW_ROOT \
    "$(cloudlab_scalar NOFDB_EVAL_DATA_ROOT "/users/${NOFDB_EVAL_USER}/data/nofdb_eval")/11_recovery_performance/raw"
}

eval11_remote_run_dir() {
  printf '%s/%s\n' "$(eval11_remote_raw_root)" "$NOFDB_EVAL_RUN_ID"
}
