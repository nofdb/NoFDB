#!/usr/bin/env bash

# shellcheck source=stages/local_lsm_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/local_lsm_common.sh"

eval09_require_config

stage="collect_summaries"
remote_run_dir="$(eval09_remote_run_dir)"
local_summary_dir="$NOFDB_EVAL_RAW_DIR/summaries"
rm -rf "$local_summary_dir"
mkdir -p "$local_summary_dir"

cloudlab_log "Eval09 collect compact summaries from $remote_run_dir"

node_indices=()
seen_node_indices=""
while IFS= read -r idx; do
  [[ -n "$idx" ]] || continue
  case " $seen_node_indices " in
    *" $idx "*)
      ;;
    *)
      node_indices+=("$idx")
      seen_node_indices+=" $idx"
      ;;
  esac
done < <(eval09_node_indices)

rc=0
for idx in "${node_indices[@]}"; do
  node_name="$(eval09_node_name_by_index "$idx")"
  host="$(eval09_node_host_by_index "$idx")"
  host_summary_dir="$local_summary_dir/$node_name"
  mkdir -p "$host_summary_dir"
  cloudlab_log "Eval09 collect summaries from $node_name ($host)"
  if ! cloudlab_tar_remote_selection_to_local "$host" "$remote_run_dir" "$host_summary_dir" \
    "find . \\( -name summary.tsv -o -name run_manifest.tsv -o -name timeline.log -o -name '*.export' -o -name '*trace_summary.tsv' -o -name '*ioengine.csv' -o -name 'spdk_nvme_perf.out' -o -name 'spdk_nvme_perf.err' \\) -print | sort > /tmp/nofdb_eval09_summary_files.txt" \
    "tr '\\n' '\\0' < /tmp/nofdb_eval09_summary_files.txt"; then
    rc=1
  fi
done

[[ "$rc" -eq 0 ]] || cloudlab_fail "Eval09 summary collection failed from one or more nodes"

if find "$local_summary_dir" -name summary.tsv -print -quit | grep -q .; then
  first_summary="$(find "$local_summary_dir" -name summary.tsv -print | sort | head -n 1)"
  {
    head -n 1 "$first_summary"
    find "$local_summary_dir" -name summary.tsv -print | sort | while IFS= read -r file; do
      tail -n +2 "$file"
    done
  } > "$NOFDB_EVAL_TABLE_DIR/eval09_summary.tsv"
  cloudlab_log "Eval09 local summary: $NOFDB_EVAL_TABLE_DIR/eval09_summary.tsv"
  python3 - "$NOFDB_EVAL_TABLE_DIR/eval09_summary.tsv" "$NOFDB_EVAL_TABLE_DIR" "$local_summary_dir" <<'PY'
import csv
import re
import sys
from pathlib import Path

summary = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
summary_root = Path(sys.argv[3])
rows = list(csv.DictReader(summary.open(newline=""), delimiter="\t"))

def parse_spdk_perf(path):
    text = path.read_text(errors="replace")
    iops = avg = p99 = ""
    for line in text.splitlines():
        total = re.search(
            r"^\s*Total\s*:\s*([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)",
            line,
        )
        if total:
            iops = total.group(1)
            avg = total.group(3)
            continue
        percentile = re.search(r"^\s*99\.00000%\s*:\s*([0-9.eE+-]+)\s*us\s*$", line)
        if percentile:
            p99 = percentile.group(1)
    return iops, avg, p99

spdk_perf_by_batch = {}
for perf_path in summary_root.rglob("spdk_nvme_perf.out"):
    if perf_path.parent.parent.name != "local_spdk_bdev":
        continue
    spdk_perf_by_batch[perf_path.parent.name] = perf_path

for row in rows:
    if row.get("method") != "local_spdk_bdev":
        continue
    perf_path = spdk_perf_by_batch.get(row.get("batch", ""))
    if perf_path is None:
        continue
    iops, avg, p99 = parse_spdk_perf(perf_path)
    if iops:
        row["throughput_kops"] = f"{float(iops) / 1000.0:.6f}"
        try:
            runtime = float(row.get("runtime_seconds") or 0)
            row["operations"] = f"{float(iops) * runtime:.0f}" if runtime > 0 else row.get("operations", "")
        except ValueError:
            pass
    if avg:
        row["avg_latency_us"] = avg
    if p99:
        row["p99_latency_us"] = p99

def write(name, selected):
    path = out_dir / name
    if rows:
        fieldnames = list(rows[0].keys())
    else:
        fieldnames = []
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames, delimiter="\t", lineterminator="\n")
        writer.writeheader()
        for row in selected:
            writer.writerow(row)

with summary.open("w", newline="") as fh:
    fieldnames = list(rows[0].keys()) if rows else []
    writer = csv.DictWriter(fh, fieldnames=fieldnames, delimiter="\t", lineterminator="\n")
    writer.writeheader()
    for row in rows:
        writer.writerow(row)

write(
    "eval09_latency_breakdown.tsv",
    [
        r for r in rows
        if (
            r.get("sampled_requests", "") not in ("", "0")
            or (
                r.get("method") == "local_spdk_bdev"
                and r.get("avg_latency_us", "") not in ("", None)
            )
        )
    ],
)
write(
    "eval09_throughput_p99.tsv",
    [
        r for r in rows
        if r.get("status") == "ok"
        and r.get("throughput_kops") not in ("", None)
        and r.get("p99_latency_us") not in ("", None)
    ],
)
PY
else
  cloudlab_fail "Eval09 no summary.tsv files collected from $remote_run_dir"
fi
