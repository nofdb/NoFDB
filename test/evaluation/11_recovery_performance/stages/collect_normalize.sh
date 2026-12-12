#!/usr/bin/env bash

# shellcheck source=stages/recovery_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/recovery_common.sh"

eval11_require_config

stage="collect_normalize"
remote_run_dir="$(eval11_remote_run_dir)"

eval11_collect_method_raw() {
  local host="$1"
  local remote_method_dir="$2"
  local local_method_dir="$3"
  local method="$4"
  local file_list_command

  case "$method" in
    rocksdb_ext4|rocksdb_blobfs)
      file_list_command='find . -maxdepth 1 -type f -name summary.tsv -print0'
      ;;
    nofdb)
      file_list_command='{ [ -f summary.tsv ] && printf "%s\0" "./summary.tsv"; find . -path "./records_*/recovery_open.tsv" -type f -print0; }'
      ;;
    *)
      cloudlab_fail "unknown Eval11 method for collection: $method"
      ;;
  esac

  rm -rf "$local_method_dir"
  mkdir -p "$local_method_dir"
  cloudlab_tar_remote_selection_to_local "$host" "$remote_method_dir" "$local_method_dir" ":" "$file_list_command"
}

eval11_method_list=()
while IFS= read -r method; do
  eval11_method_list+=("$method")
done < <(eval11_methods)
for method in "${eval11_method_list[@]}"; do
  [[ -n "$method" ]] || continue
  idx="$(eval11_method_node_index "$method")"
  host="$(eval11_node_host_by_index "$idx")"
  node_name="$(eval11_node_name_by_index "$idx")"
  remote_method_dir="$remote_run_dir/$node_name/$method"
  local_node_dir="$NOFDB_EVAL_RAW_DIR/$node_name"
  if cloudlab_ssh_bash "$host" "test -d $(cloudlab_q "$remote_method_dir")"; then
    cloudlab_log "Eval11 collect $method summary raw files from $node_name ($host)"
    mkdir -p "$local_node_dir"
    eval11_collect_method_raw "$host" "$remote_method_dir" "$local_node_dir/$method" "$method"
  elif [[ -d "$local_node_dir/$method" ]]; then
    cloudlab_log "Eval11 keep existing local $method raw results for $node_name"
  else
    cloudlab_fail "missing Eval11 raw results for $method: remote=$host:$remote_method_dir local=$local_node_dir/$method"
  fi
done

python3 "$NOFDB_EVAL_TEST_DIR/tools/normalize_recovery_results.py" \
  --repo "$NOFDB_EVAL_REPO_ROOT" \
  --run-id "$NOFDB_EVAL_RUN_ID" \
  --raw-dir "$NOFDB_EVAL_RAW_DIR" \
  --normalized-dir "$NOFDB_EVAL_NORMALIZED_DIR" \
  --table-dir "$NOFDB_EVAL_TABLE_DIR" \
  --record-counts "${NOFDB_EVAL11_RECORD_COUNTS[@]}"

cloudlab_log "Eval11 normalized results: $NOFDB_EVAL_NORMALIZED_DIR/recovery_summary.tsv"
