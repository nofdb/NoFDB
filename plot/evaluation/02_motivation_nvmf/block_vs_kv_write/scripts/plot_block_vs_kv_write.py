#!/usr/bin/env python3

import argparse
import csv
import math
import re
import statistics
from pathlib import Path
from typing import Optional

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


SYSTEM_ORDER = [
    "spdk_nof_tcp",
    "spdk_nof_rdma",
    "rpc_kv_tcp",
    "rpc_kv_rdma",
]

SYSTEM_LABELS = {
    "spdk_nof_tcp": "SPDK NVMe-oF TCP",
    "spdk_nof_rdma": "SPDK NVMe-oF RDMA",
    "rpc_kv_tcp": "RPC+KV TCP",
    "rpc_kv_rdma": "RPC+KV RDMA",
}

SYSTEM_FAMILIES = {
    "spdk_nof_tcp": "SPDK NVMe",
    "spdk_nof_rdma": "SPDK NVMe",
    "rpc_kv_tcp": "RPC+KV",
    "rpc_kv_rdma": "RPC+KV",
}

SYSTEM_TRANSPORTS = {
    "spdk_nof_tcp": "tcp",
    "spdk_nof_rdma": "rdma",
    "rpc_kv_tcp": "tcp",
    "rpc_kv_rdma": "rdma",
}

FAMILY_STYLES = {
    "SPDK NVMe": {"color": "#0B63A5", "marker": "D"},
    "RPC+KV": {"color": "#B3342B", "marker": "p"},
}

TRANSPORT_STYLES = {
    "tcp": {"linestyle": "-", "overlay_marker": None},
    "rdma": {"linestyle": (0, (3.8, 2.0)), "overlay_marker": "o"},
}

PLOT_FONT_SIZE = 10.8
PANEL_BOX_ASPECT = 0.80
LINE_ALPHA = 0.58

plt.rcParams.update({
    "figure.dpi": 150,
    "savefig.dpi": 300,
    "pdf.fonttype": 42,
    "ps.fonttype": 42,
    "font.family": "serif",
    "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
    "font.size": PLOT_FONT_SIZE,
    "axes.labelsize": PLOT_FONT_SIZE,
    "axes.titlesize": PLOT_FONT_SIZE,
    "legend.fontsize": PLOT_FONT_SIZE,
    "xtick.labelsize": PLOT_FONT_SIZE,
    "ytick.labelsize": PLOT_FONT_SIZE,
    "axes.linewidth": 0.8,
    "xtick.major.width": 0.75,
    "ytick.major.width": 0.75,
    "xtick.direction": "out",
    "ytick.direction": "out",
})


def read_csv(path: Path) -> list[dict]:
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def write_csv(path: Path, rows: list[dict], fieldnames: Optional[list[str]] = None):
    path.parent.mkdir(parents=True, exist_ok=True)
    if not fieldnames:
        fieldnames = list(rows[0].keys()) if rows else []
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def parse_float(text: str, pattern: str) -> float:
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        return math.nan
    return float(match.group(1))


def parse_ycsb_export(path: Path) -> dict:
    text = path.read_text(errors="replace")
    run_match = re.search(r"# Run duration \(sec\):\s*([0-9.]+)(.*)", text, re.DOTALL)
    if run_match:
        phase = "run"
        section = run_match.group(0)
        duration_sec = parse_float(section, r"# Run duration \(sec\):\s*([0-9.]+)")
        operations = parse_float(section, r"# Run operations:\s*([0-9.]+)")
        throughput_kops = parse_float(section, r"# Run throughput \(KOPS\):\s*([0-9.]+)")
        target_seconds = parse_float(section, r"# Run target duration \(sec\):\s*([0-9.]+)")
    else:
        phase = "load"
        section = text
        duration_sec = parse_float(section, r"# Load duration \(sec\):\s*([0-9.]+)")
        operations = parse_float(section, r"# Loading records:\s*([0-9.]+)")
        throughput_kops = parse_float(section, r"# Load throughput \(KOPS\):\s*([0-9.]+)")
        target_seconds = parse_float(section, r"# Load target duration \(sec\):\s*([0-9.]+)")
    avg_latency_us = parse_float(section, r"Count:\s*[0-9.]+\s+Average:\s*([0-9.]+)")
    p99_latency_us = parse_float(section, r"Percentiles\(us\):.*?P99:\s*([0-9.]+)")

    throughput_ops = throughput_kops * 1000.0 if not math.isnan(throughput_kops) else math.nan
    if math.isnan(throughput_ops) and duration_sec > 0:
        throughput_ops = operations / duration_sec

    return {
        "phase": phase,
        "run_duration_sec": duration_sec,
        "run_target_duration_sec": target_seconds,
        "operations": operations,
        "throughput_ops_per_sec": throughput_ops,
        "latency_us": avg_latency_us,
        "p99_latency_us": p99_latency_us,
    }


def parse_round_env(path: Path) -> dict:
    data = {}
    if not path.exists():
        return data
    for line in path.read_text(errors="replace").splitlines():
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        data[key] = value
    return data


def normalize_bool_text(value: str) -> Optional[bool]:
    lowered = value.strip().strip('"').strip("'").lower()
    if lowered in {"1", "true", "yes", "y", "on", "rdma"}:
        return True
    if lowered in {"0", "false", "no", "n", "off", "tcp"}:
        return False
    return None


def infer_brpc_transport(env: dict, run_id: str) -> str:
    keys = [
        "use_rdma",
        "USE_RDMA",
        "NOFDB_EVAL_BRPC_ROCKSDB_USE_RDMA",
        "NOFDB_EVAL_USE_RDMA",
    ]
    for key in keys:
        if key in env:
            enabled = normalize_bool_text(env[key])
            if enabled is not None:
                return "rdma" if enabled else "tcp"

    run_id_lower = run_id.lower()
    if "tcp" in run_id_lower:
        return "tcp"
    if "rdma" in run_id_lower:
        return "rdma"
    return "rdma"


def parse_server_cpu(path: Optional[Path], phase: str) -> float:
    if path is None or not path.is_file():
        return math.nan
    text = path.read_text(errors="replace")
    markers = []
    if phase == "load":
        markers.append("===== Load Statistics:")
    if phase == "run":
        markers.append("===== Transaction Statistics:")
    markers.extend(["===== Load Statistics:", "===== Transaction Statistics:"])

    seen = set()
    for marker in markers:
        if marker in seen:
            continue
        seen.add(marker)
        idx = text.find(marker)
        if idx >= 0:
            section = text[idx:]
            value = parse_float(section, r"Avg CPU utilization \(percent\):\s*([0-9.]+)")
            if not math.isnan(value):
                return value
    return math.nan


def parse_process_cpu_csv(path: Optional[Path]) -> tuple[float, int]:
    if path is None or not path.is_file():
        return math.nan, 0
    values = []
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            try:
                values.append(float(row.get("cpu_percent", "nan")))
            except ValueError:
                continue
    if not values:
        return math.nan, 0
    return sum(values) / len(values), len(values)


def path_part_after(parts: tuple[str, ...], token: str) -> str:
    if token not in parts:
        return ""
    idx = parts.index(token)
    return parts[idx + 1] if idx + 1 < len(parts) else ""


def path_part_matching(parts: tuple[str, ...], pattern: str) -> str:
    for part in parts:
        if re.fullmatch(pattern, part):
            return part
    return ""


def parse_brpc_raw(raw_stage: Path, output_run_id: str, source_run_id: str, kv_size: int) -> list[dict]:
    rows = []
    for export_path in sorted(raw_stage.rglob("ycsb.export.log")):
        parts = export_path.parts
        pair_name = path_part_matching(parts, r"pair\d+")
        thread_part = path_part_after(parts, "client")
        if not pair_name or not thread_part.startswith("threads_"):
            continue
        thread_count = int(thread_part.replace("threads_", ""))
        client_round = export_path.parent
        env = parse_round_env(client_round / "round.env")
        transport = infer_brpc_transport(env, source_run_id)
        system = f"rpc_kv_{transport}"
        metrics = parse_ycsb_export(export_path)

        server_logs = sorted(raw_stage.rglob(f"{pair_name}/server/threads_{thread_count}/server.stdout.log"))
        server_log = server_logs[0] if server_logs else None
        internal_cpu = parse_server_cpu(server_log, metrics["phase"])

        process_cpu_csvs = sorted(raw_stage.rglob(f"{pair_name}/server/threads_{thread_count}/server_process_cpu.csv"))
        process_cpu_csv = process_cpu_csvs[0] if process_cpu_csvs else None
        external_cpu, external_samples = parse_process_cpu_csv(process_cpu_csv)
        server_cpu = external_cpu if not math.isnan(external_cpu) else internal_cpu

        throughput_ops = metrics["throughput_ops_per_sec"]
        rows.append({
            "run_id": output_run_id,
            "system": system,
            "transport": transport,
            "system_label": SYSTEM_LABELS[system],
            "pair": pair_name,
            "thread_count": thread_count,
            "phase": metrics["phase"],
            "load_seconds": env.get("load_seconds", ""),
            "throughput_ops_per_sec": throughput_ops,
            "throughput_mib_per_sec": throughput_ops * kv_size / (1024 * 1024),
            "latency_us": metrics["latency_us"],
            "p99_latency_us": metrics["p99_latency_us"],
            "server_cpu_percent": server_cpu,
            "server_cpu_internal_percent": internal_cpu,
            "server_cpu_process_avg_percent": external_cpu,
            "server_cpu_process_samples": external_samples,
            "run_duration_sec": metrics["run_duration_sec"],
            "run_target_duration_sec": metrics["run_target_duration_sec"],
            "operations": metrics["operations"],
            "source_run_id": source_run_id,
            "source_path": str(export_path),
            "server_log": str(server_log) if server_log else "",
            "server_process_cpu_csv": str(process_cpu_csv) if process_cpu_csv else "",
            "rdma_device": env.get("rdma_device", ""),
            "server_rdma_device": env.get("server_rdma_device", env.get("rdma_device", "")),
            "client_rdma_device": env.get("client_rdma_device", env.get("rdma_device", "")),
            "use_rdma": env.get(
                "use_rdma",
                env.get("NOFDB_EVAL_BRPC_ROCKSDB_USE_RDMA", env.get("USE_RDMA", "")),
            ),
        })
    return rows


def import_spdk_block_rows(path: Path, source_run_id: str, run_id: str) -> list[dict]:
    rows = []
    protocol_to_system = {
        "spdk_nof_tcp": "spdk_nof_tcp",
        "spdk_nof_rdma": "spdk_nof_rdma",
    }
    for row in read_csv(path):
        system = protocol_to_system.get(row.get("protocol", ""))
        if not system:
            continue
        transport = SYSTEM_TRANSPORTS[system]
        rows.append({
            "run_id": run_id,
            "system": system,
            "transport": transport,
            "system_label": SYSTEM_LABELS[system],
            "thread_count": int(row["threads"]),
            "throughput_ops_per_sec": float(row["iops"]),
            "throughput_mib_per_sec": float(row["bw_mib_per_sec"]),
            "latency_us": float(row["clat_mean_us"]),
            "p99_latency_us": float(row["clat_p99_us"]),
            "server_cpu_percent": float(row["cpu_avg_percent"]),
            "source_run_id": source_run_id,
            "source_path": str(path),
            "samples": 1,
        })
    return rows


def safe_stats(values: list[float]) -> dict:
    values = [v for v in values if not math.isnan(v)]
    if not values:
        return {
            "mean": math.nan,
            "median": math.nan,
            "min": math.nan,
            "max": math.nan,
            "stddev": math.nan,
        }
    return {
        "mean": statistics.mean(values),
        "median": statistics.median(values),
        "min": min(values),
        "max": max(values),
        "stddev": statistics.stdev(values) if len(values) > 1 else 0.0,
    }


def aggregate_brpc(rows: list[dict], run_id: str) -> list[dict]:
    by_series: dict[tuple[str, str, int], list[dict]] = {}
    for row in rows:
        key = (row["system"], row["transport"], int(row["thread_count"]))
        by_series.setdefault(key, []).append(row)

    combined = []
    for (system, transport, thread_count), group in sorted(
        by_series.items(),
        key=lambda item: (SYSTEM_ORDER.index(item[0][0]), item[0][2]),
    ):
        throughput = safe_stats([float(r["throughput_ops_per_sec"]) for r in group])
        throughput_mib = safe_stats([float(r["throughput_mib_per_sec"]) for r in group])
        latency = safe_stats([float(r["latency_us"]) for r in group])
        p99_latency = safe_stats([float(r["p99_latency_us"]) for r in group])
        cpu = safe_stats([float(r["server_cpu_percent"]) for r in group])
        source_run_ids = ";".join(sorted({r["source_run_id"] for r in group if r["source_run_id"]}))
        phases = ";".join(sorted({r["phase"] for r in group if r["phase"]}))
        load_seconds = ";".join(sorted({str(r["load_seconds"]) for r in group if str(r["load_seconds"])}))
        combined.append({
            "run_id": run_id,
            "system": system,
            "transport": transport,
            "system_label": SYSTEM_LABELS[system],
            "thread_count": thread_count,
            "phase": phases,
            "load_seconds": load_seconds,
            "throughput_ops_per_sec": throughput["median"],
            "throughput_mib_per_sec": throughput_mib["median"],
            "latency_us": latency["median"],
            "p99_latency_us": p99_latency["median"],
            "server_cpu_percent": cpu["median"],
            "source_run_id": source_run_ids,
            "source_path": f"brpc_rocksdb_write/{transport}",
            "samples": len(group),
            "throughput_ops_mean": throughput["mean"],
            "throughput_ops_min": throughput["min"],
            "throughput_ops_max": throughput["max"],
            "throughput_ops_stddev": throughput["stddev"],
            "latency_us_mean": latency["mean"],
            "latency_us_min": latency["min"],
            "latency_us_max": latency["max"],
            "latency_us_stddev": latency["stddev"],
            "p99_latency_us_mean": p99_latency["mean"],
            "p99_latency_us_min": p99_latency["min"],
            "p99_latency_us_max": p99_latency["max"],
            "p99_latency_us_stddev": p99_latency["stddev"],
            "server_cpu_mean": cpu["mean"],
            "server_cpu_min": cpu["min"],
            "server_cpu_max": cpu["max"],
            "server_cpu_stddev": cpu["stddev"],
        })
    return combined


def style_axis(ax):
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.set_box_aspect(PANEL_BOX_ASPECT)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="both", which="major", pad=1.6)


def system_sort_key(system: str) -> int:
    return SYSTEM_ORDER.index(system) if system in SYSTEM_ORDER else len(SYSTEM_ORDER)


def plot_style(system: str, compact: bool = False) -> dict:
    family = SYSTEM_FAMILIES[system]
    transport = SYSTEM_TRANSPORTS[system]
    family_style = FAMILY_STYLES[family]
    transport_style = TRANSPORT_STYLES[transport]
    color = family_style["color"]
    return {
        "color": color,
        "marker": family_style["marker"],
        "linestyle": transport_style["linestyle"],
        "linewidth": 1.05 if compact else 1.18,
        "markersize": 3.8 if compact else 4.5,
        "markeredgewidth": 0.82 if compact else 0.98,
        "markeredgecolor": color,
        "markerfacecolor": (1.0, 1.0, 1.0, 0.68) if compact else "white",
        "fillstyle": "full",
        "clip_on": False,
        "label": SYSTEM_LABELS[system],
    }


def overlay_style(system: str, compact: bool = False) -> Optional[dict]:
    transport = SYSTEM_TRANSPORTS[system]
    overlay_marker = TRANSPORT_STYLES[transport]["overlay_marker"]
    if overlay_marker is None:
        return None
    color = FAMILY_STYLES[SYSTEM_FAMILIES[system]]["color"]
    return {
        "color": color,
        "marker": overlay_marker,
        "linestyle": "None",
        "markersize": 0.95 if compact else 1.45,
        "markeredgewidth": 0.45 if compact else 0.68,
        "markerfacecolor": color,
        "clip_on": False,
        "label": "_nolegend_",
    }


def plot_system(
    ax,
    x: list[float],
    y: list[float],
    system: str,
    compact: bool = False,
    marker_scale: float = 1.0,
    connect: bool = True,
):
    style = plot_style(system, compact=compact)
    line_style = {
        "color": style["color"],
        "linestyle": style["linestyle"],
        "linewidth": style["linewidth"],
        "alpha": LINE_ALPHA,
        "zorder": 2,
    }
    marker_style = dict(style)
    marker_style["linestyle"] = "None"
    marker_style["markersize"] *= marker_scale
    marker_style["markeredgewidth"] *= marker_scale
    marker_style["zorder"] = 4
    if connect:
        ax.plot(x, y, **line_style)
    ax.plot(x, y, **marker_style)
    overlay = overlay_style(system, compact=compact)
    if overlay:
        overlay["markersize"] *= marker_scale
        overlay["markeredgewidth"] *= marker_scale
        overlay["zorder"] = marker_style["zorder"]
        ax.plot(x, y, **overlay)


def legend_handle(system: str, connect: bool = True, marker_scale: float = 1.0):
    style = plot_style(system)
    base = Line2D(
        [0],
        [0],
        color=style["color"],
        marker=style["marker"],
        linestyle=style["linestyle"] if connect else "None",
        linewidth=style["linewidth"],
        markersize=style["markersize"] * marker_scale,
        markeredgewidth=style["markeredgewidth"] * marker_scale,
        markeredgecolor=style["markeredgecolor"],
        markerfacecolor="white",
        fillstyle="full",
    )
    overlay = overlay_style(system)
    if not overlay:
        return base
    inner = Line2D(
        [0],
        [0],
        color=overlay["color"],
        marker=overlay["marker"],
        linestyle="None",
        markersize=overlay["markersize"] * marker_scale,
        markeredgewidth=overlay["markeredgewidth"] * marker_scale,
        markerfacecolor=overlay["markerfacecolor"],
    )
    return (base, inner)


def plot_rows(rows: list[dict], output: Path):
    output.parent.mkdir(parents=True, exist_ok=True)
    for png in output.parent.glob("*.png"):
        png.unlink()

    fig_w, fig_h = 5.48, 2.68
    ax_w = 1.88
    ax_h = ax_w * PANEL_BOX_ASPECT
    ax_bottom = 0.62
    ax_left = 0.56
    ax_gap = 0.62
    legend_bottom = ax_bottom + ax_h + 0.045
    fig = plt.figure(figsize=(fig_w, fig_h))
    ax_lat = fig.add_axes([
        ax_left / fig_w,
        ax_bottom / fig_h,
        ax_w / fig_w,
        ax_h / fig_h,
    ])
    ax_cpu = fig.add_axes([
        (ax_left + ax_w + ax_gap) / fig_w,
        ax_bottom / fig_h,
        ax_w / fig_w,
        ax_h / fig_h,
    ])

    max_kops = 0.0
    max_latency = 0.0
    max_cpu = 0.0
    for system in SYSTEM_ORDER:
        points = [r for r in rows if r["system"] == system]
        points.sort(key=lambda r: int(r["thread_count"]))
        if not points:
            continue
        x = [float(r["throughput_ops_per_sec"]) / 1000.0 for r in points]
        y_lat = [float(r["p99_latency_us"]) for r in points]
        y_cpu = [float(r["server_cpu_percent"]) for r in points]
        max_kops = max(max_kops, max(x, default=0.0))
        max_latency = max(max_latency, max(y_lat, default=0.0))
        max_cpu = max(max_cpu, max(y_cpu, default=0.0))
        plot_system(ax_lat, x, y_lat, system)
        plot_system(ax_cpu, x, y_cpu, system)

    ax_lat.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_lat.set_ylabel("p99 Latency (us)", labelpad=1.0)
    ax_lat.set_xlim(0, max_kops * 1.08 if max_kops > 0 else 1)
    ax_lat.set_ylim(0, max_latency * 1.12 if max_latency > 0 else 1)
    ax_lat.xaxis.set_major_locator(MaxNLocator(nbins=5))
    style_axis(ax_lat)

    ax_cpu.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_cpu.set_ylabel("Server CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_xlim(0, max_kops * 1.08 if max_kops > 0 else 1)
    ax_cpu.set_ylim(0, max_cpu * 1.14 if max_cpu > 0 else 1)
    ax_cpu.xaxis.set_major_locator(MaxNLocator(nbins=5))
    style_axis(ax_cpu)

    plotted_systems = [system for system in SYSTEM_ORDER if any(r["system"] == system for r in rows)]
    handles = [legend_handle(system) for system in plotted_systems]
    labels = [SYSTEM_LABELS[system] for system in plotted_systems]
    fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / fig_h),
        ncol=2,
        frameon=False,
        columnspacing=0.82,
        handlelength=1.38,
        handletextpad=0.28,
        labelspacing=0.0,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )
    fig.text(
        0.5,
        0.045,
        "(b) Block-based vs. RPC-based KV replication",
        ha="center",
        va="bottom",
        fontsize=PLOT_FONT_SIZE,
        fontweight="normal",
    )

    fig.savefig(output, bbox_inches="tight", pad_inches=0.01)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--block-source-run-id", default="paper_current")
    parser.add_argument(
        "--brpc-source-run-id",
        action="append",
        default=[],
        help="Raw bRPC+RocksDB run ID to import. Repeat for TCP/RDMA runs. Defaults to --run-id.",
    )
    parser.add_argument("--kv-size", type=int, default=1024)
    args = parser.parse_args()

    repo = Path(args.repo_root).resolve()
    exp = "02_motivation_nvmf/block_vs_kv_write"
    normalized_dir = repo / "data" / "evaluation" / exp / "normalized" / args.run_id
    metrics_dir = repo / "data" / "evaluation" / exp / "metrics" / args.run_id
    figure_dir = repo / "plot" / "evaluation" / exp / "figures" / args.run_id
    table_dir = repo / "plot" / "evaluation" / exp / "tables" / args.run_id

    block_exp = repo / "data" / "evaluation" / "02_motivation_nvmf"
    if args.block_source_run_id == "paper_current":
        block_source = block_exp / "paper_current" / "combined_metrics.csv"
    else:
        block_source = block_exp / "metrics" / args.block_source_run_id / "combined_metrics.csv"
    if not block_source.exists():
        raise FileNotFoundError(f"missing reused block source: {block_source}")

    normalized_dir.mkdir(parents=True, exist_ok=True)
    metrics_dir.mkdir(parents=True, exist_ok=True)
    figure_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    source_note = repo / "data" / "evaluation" / exp / "raw" / args.run_id / "reused_block_source.txt"
    source_note.parent.mkdir(parents=True, exist_ok=True)
    source_note.write_text(f"{block_source}\n")

    brpc_source_run_ids = args.brpc_source_run_id or [args.run_id]
    brpc_source_note = repo / "data" / "evaluation" / exp / "raw" / args.run_id / "brpc_source_runs.txt"
    brpc_source_note.write_text("\n".join(brpc_source_run_ids) + "\n")

    brpc_rows = []
    for source_run_id in brpc_source_run_ids:
        raw_stage = repo / "data" / "evaluation" / exp / "raw" / source_run_id / "brpc_rocksdb_write"
        if raw_stage.exists():
            brpc_rows.extend(parse_brpc_raw(raw_stage, args.run_id, source_run_id, args.kv_size))

    spdk_rows = import_spdk_block_rows(block_source, args.block_source_run_id, args.run_id)
    brpc_combined = aggregate_brpc(brpc_rows, args.run_id)
    combined = spdk_rows + brpc_combined
    combined.sort(key=lambda r: (system_sort_key(r["system"]), int(r["thread_count"])))

    brpc_fields = [
        "run_id", "system", "transport", "system_label", "pair", "thread_count",
        "phase", "load_seconds",
        "throughput_ops_per_sec", "throughput_mib_per_sec", "latency_us",
        "p99_latency_us",
        "server_cpu_percent", "server_cpu_internal_percent",
        "server_cpu_process_avg_percent", "server_cpu_process_samples",
        "run_duration_sec", "run_target_duration_sec", "operations",
        "source_run_id", "source_path", "server_log", "server_process_cpu_csv",
        "rdma_device", "server_rdma_device", "client_rdma_device", "use_rdma",
    ]
    block_fields = [
        "run_id", "system", "transport", "system_label", "thread_count",
        "throughput_ops_per_sec", "throughput_mib_per_sec", "latency_us",
        "p99_latency_us",
        "server_cpu_percent", "source_run_id", "source_path", "samples",
    ]
    combined_fields = [
        "run_id", "system", "transport", "system_label", "thread_count",
        "phase", "load_seconds",
        "throughput_ops_per_sec", "throughput_mib_per_sec", "latency_us",
        "p99_latency_us",
        "server_cpu_percent", "source_run_id", "source_path", "samples",
        "throughput_ops_mean", "throughput_ops_min", "throughput_ops_max",
        "throughput_ops_stddev", "latency_us_mean", "latency_us_min",
        "latency_us_max", "latency_us_stddev",
        "p99_latency_us_mean", "p99_latency_us_min", "p99_latency_us_max",
        "p99_latency_us_stddev",
        "server_cpu_mean", "server_cpu_min", "server_cpu_max", "server_cpu_stddev",
    ]

    write_csv(normalized_dir / "brpc_rocksdb_metrics.csv", brpc_rows, brpc_fields)
    write_csv(normalized_dir / "reused_spdk_block_metrics.csv", spdk_rows, block_fields)
    write_csv(metrics_dir / "combined_metrics.csv", combined, combined_fields)
    write_csv(table_dir / "combined_metrics.csv", combined, combined_fields)

    if combined:
        plot_rows(combined, figure_dir / "motivation2_2_block_vs_kv_write.pdf")


if __name__ == "__main__":
    main()
