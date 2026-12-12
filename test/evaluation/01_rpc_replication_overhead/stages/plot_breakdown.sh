#!/usr/bin/env bash

cassandra_raw="${NOFDB_EVAL_01_CASSANDRA_RAW_DIR:-$NOFDB_EVAL_RAW_DIR/cassandra_baseline}"
brpc_raw="${NOFDB_EVAL_01_BRPC_ROCKSDB_RAW_DIR:-$NOFDB_EVAL_RAW_DIR/brpc_rocksdb_baseline}"
plot_script="$NOFDB_EVAL_REPO_ROOT/plot/evaluation/01_rpc_replication_overhead/scripts/plot_latency_breakdown.py"
out_pdf="$NOFDB_EVAL_FIGURE_DIR/latency_breakdown_rf3.pdf"
metrics_tsv="$NOFDB_EVAL_METRICS_DIR/latency_breakdown_rf3.tsv"
thread1_metrics="${NOFDB_EVAL_01_THREAD1_METRICS:-}"
require_complete_ops="${NOFDB_EVAL_LATENCY_BREAKDOWN_REQUIRE_COMPLETE_OPS:-}"

if [[ ! -f "$plot_script" ]]; then
  cloudlab_log "skip plot: missing local plot script $plot_script"
  return 0
fi
if [[ ! -d "$cassandra_raw" ]]; then
  cloudlab_log "skip plot: missing Cassandra raw directory $cassandra_raw"
  return 0
fi
if [[ ! -d "$brpc_raw" ]]; then
  cloudlab_log "skip plot: missing bRPC+RocksDB raw directory $brpc_raw"
  return 0
fi

thread_values=()
if declare -p NOFDB_EVAL_BRPC_ROCKSDB_THREAD_SWEEP >/dev/null 2>&1; then
  eval 'thread_values=("${NOFDB_EVAL_BRPC_ROCKSDB_THREAD_SWEEP[@]}")'
elif declare -p NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
  eval 'thread_values=("${NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP[@]}")'
else
  thread_values=(1)
fi

plot_args=()
metrics_args=()
if [[ -n "$thread1_metrics" ]]; then
  if [[ ! -f "$thread1_metrics" ]]; then
    cloudlab_fail "Experiment 01 thread-1 metrics file is missing: $thread1_metrics"
  fi
  mapped_thread1="$NOFDB_EVAL_METRICS_DIR/eval05_thread1_for_eval01.tsv"
  mkdir -p "$NOFDB_EVAL_METRICS_DIR"
  awk -F '\t' '
    BEGIN { OFS = FS }
    NR == 1 {
      for (i = 1; i <= NF; i++) {
        idx[$i] = i
      }
      if (!idx["system"] || !idx["rf"] || !idx["threads"]) {
        exit 43
      }
      print
      next
    }
    {
      sys = $idx["system"]
      op = idx["operation_kind"] ? $idx["operation_kind"] : "random_write"
      rf = $idx["rf"]
      threads = $idx["threads"]
      if (rf == "3" && threads == "1" && op == "random_write" &&
          (sys == "Cassandra" || sys == "RPC-rep" ||
           sys == "bRPC+RocksDB RPC-rep RDMA" ||
           sys == "KVS with RPC over RDMA")) {
        if (sys == "RPC-rep" || sys == "bRPC+RocksDB RPC-rep RDMA") {
          $idx["system"] = "KVS with RPC over RDMA"
        }
        print
        count++
      }
    }
    END {
      if (count != 2) {
        exit 42
      }
    }
  ' "$thread1_metrics" > "$mapped_thread1" || {
    rc=$?
    cloudlab_fail "failed to extract Experiment 05 thread-1 Cassandra/RPC-rep rows for Experiment 01 (rc=$rc)"
  }
  metrics_args+=(--metrics-input "$mapped_thread1")
fi

for threads in "${thread_values[@]}"; do
  plot_args+=(--input "Cassandra:${threads}=$cassandra_raw")
  plot_args+=(--input "KVS with RPC over RDMA:${threads}=$brpc_raw")
done

if [[ -n "$require_complete_ops" ]]; then
  plot_args+=(--require-complete-ops "$require_complete_ops")
fi

python3 "$plot_script" \
  "${metrics_args[@]}" \
  "${plot_args[@]}" \
  --rf 3 \
  --metrics-out "$metrics_tsv" \
  --out "$out_pdf" \
  --title ""
