#!/usr/bin/env python3

import argparse
import csv
import json
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


PROTOCOL_ORDER = [
    "iscsi_tcp",
    "iscsi_rdma",
    "nof_tcp",
    "nof_rdma",
    "spdk_nof_tcp",
    "spdk_nof_rdma",
]

PROTOCOL_LABELS = {
    "iscsi_tcp": "iSCSI TCP",
    "iscsi_rdma": "iSCSI RDMA",
    "nof_tcp": "Kernel NVMe-oF TCP",
    "nof_rdma": "Kernel NVMe-oF RDMA",
    "spdk_nof_tcp": "SPDK NVMe-oF TCP",
    "spdk_nof_rdma": "SPDK NVMe-oF RDMA",
}

PROTOCOL_FAMILIES = {
    "iscsi_tcp": "iSCSI",
    "iscsi_rdma": "iSCSI",
    "nof_tcp": "Kernel NVMe",
    "nof_rdma": "Kernel NVMe",
    "spdk_nof_tcp": "SPDK NVMe",
    "spdk_nof_rdma": "SPDK NVMe",
}

NETWORK_TYPES = {
    "iscsi_tcp": "TCP",
    "iscsi_rdma": "RDMA",
    "nof_tcp": "TCP",
    "nof_rdma": "RDMA",
    "spdk_nof_tcp": "TCP",
    "spdk_nof_rdma": "RDMA",
}

FAMILY_STYLES = {
    "iSCSI": {"color": "#7A4FA3", "marker": "o"},
    "Kernel NVMe": {"color": "#C15A2E", "marker": "s"},
    "SPDK NVMe": {"color": "#0B63A5", "marker": "D"},
}

NETWORK_STYLES = {
    "TCP": {"linestyle": "-", "overlay_marker": None},
    "RDMA": {"linestyle": (0, (3.8, 2.0)), "overlay_marker": "o"},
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


def load_fio_json(path: Path) -> dict:
    text = path.read_text(errors="replace")
    start = text.find("{")
    if start < 0:
        raise ValueError(f"missing JSON object in {path}")
    return json.loads(text[start:])


def parse_protocol_and_threads(path: Path) -> tuple[str, int]:
    name = path.name
    protocol = name.split("-bs_", 1)[0].replace("fio-", "")
    threads = int(name.rsplit("threads_", 1)[1].split(".", 1)[0])
    return protocol, threads


def read_cpu_values(path: Path) -> list[float]:
    values = []
    with path.open(newline="", errors="replace") as fh:
        reader = csv.reader(fh)
        next(reader, None)
        for row in reader:
            for cell in reversed(row):
                try:
                    values.append(float(cell))
                    break
                except ValueError:
                    continue
    if len(values) > 1:
        values = values[1:]
    return values


def summarize(raw_root: Path):
    fio_rows = []
    cpu_rows = []

    for path in sorted(raw_root.rglob("fio-*.json")):
        protocol, threads = parse_protocol_and_threads(path)
        data = load_fio_json(path)
        job = data["jobs"][0]
        write = job.get("write", {})
        clat = write.get("clat_ns", {})
        clat_percentiles = clat.get("percentile", {})
        fio_rows.append({
            "protocol": protocol,
            "threads": threads,
            "error": int(job.get("error", 0)),
            "iops": float(write.get("iops", 0.0)),
            "bw_bytes_per_sec": float(write.get("bw_bytes", 0.0)),
            "bw_mib_per_sec": float(write.get("bw_bytes", 0.0)) / (1024 * 1024),
            "clat_mean_us": float(clat.get("mean", 0.0)) / 1000.0,
            "clat_p99_us": float(clat_percentiles.get("99.000000", math.nan)) / 1000.0,
            "job_runtime_ms": int(job.get("job_runtime", 0)),
            "json_path": str(path),
        })

    for path in sorted(raw_root.rglob("cpu-*.csv")):
        name = path.name
        protocol = name.split("-bs_", 1)[0].replace("cpu-", "")
        threads = int(name.rsplit("threads_", 1)[1].split(".", 1)[0])
        values = read_cpu_values(path)
        avg = sum(values) / len(values) if values else math.nan
        peak = max(values) if values else math.nan
        cpu_rows.append({
            "protocol": protocol,
            "threads": threads,
            "cpu_avg_percent": avg,
            "cpu_peak_percent": peak,
            "samples": len(values),
            "csv_path": str(path),
        })

    return fio_rows, cpu_rows


def write_csv(path: Path, rows: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        return
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)


def read_combined_csv(path: Path) -> list[dict]:
    numeric_float_fields = {
        "iops",
        "bw_mib_per_sec",
        "clat_mean_us",
        "clat_p99_us",
        "cpu_avg_percent",
        "cpu_peak_percent",
    }
    numeric_int_fields = {"threads", "error", "cpu_samples"}
    rows = []
    with path.open(newline="") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            converted = {}
            for key, value in row.items():
                if key in numeric_int_fields:
                    converted[key] = int(float(value))
                elif key in numeric_float_fields:
                    converted[key] = float(value)
                else:
                    converted[key] = value
            rows.append(converted)
    rows.sort(key=lambda r: (PROTOCOL_ORDER.index(r["protocol"]), r["threads"]))
    return rows


def join_rows(fio_rows, cpu_rows):
    cpu_by_key = {(r["protocol"], r["threads"]): r for r in cpu_rows}
    combined = []
    for row in fio_rows:
        cpu = cpu_by_key.get((row["protocol"], row["threads"]), {})
        combined.append({
            "protocol": row["protocol"],
            "threads": row["threads"],
            "error": row["error"],
            "iops": row["iops"],
            "bw_mib_per_sec": row["bw_mib_per_sec"],
            "clat_mean_us": row["clat_mean_us"],
            "clat_p99_us": row["clat_p99_us"],
            "cpu_avg_percent": cpu.get("cpu_avg_percent", math.nan),
            "cpu_peak_percent": cpu.get("cpu_peak_percent", math.nan),
            "cpu_samples": cpu.get("samples", 0),
        })
    combined.sort(key=lambda r: (PROTOCOL_ORDER.index(r["protocol"]), r["threads"]))
    return combined


def style_axis(ax):
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.set_box_aspect(PANEL_BOX_ASPECT)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="both", which="major", pad=1.6)


def protocol_points(rows, protocol):
    points = [r for r in rows if r["protocol"] == protocol]
    points.sort(key=lambda r: r["threads"])
    return points


def plot_style(protocol, compact=False):
    family = PROTOCOL_FAMILIES[protocol]
    network = NETWORK_TYPES[protocol]
    family_style = FAMILY_STYLES[family]
    network_style = NETWORK_STYLES[network]
    color = family_style["color"]
    return {
        "color": color,
        "marker": family_style["marker"],
        "linestyle": network_style["linestyle"],
        "linewidth": 1.05 if compact else 1.18,
        "markersize": 3.8 if compact else 4.5,
        "markeredgewidth": 0.82 if compact else 0.98,
        "markeredgecolor": color,
        "markerfacecolor": (1.0, 1.0, 1.0, 0.68) if compact else "white",
        "fillstyle": "full",
        "clip_on": False,
        "label": PROTOCOL_LABELS[protocol],
    }


def overlay_style(protocol, compact=False):
    network = NETWORK_TYPES[protocol]
    overlay_marker = NETWORK_STYLES[network]["overlay_marker"]
    if overlay_marker is None:
        return None
    return {
        "color": FAMILY_STYLES[PROTOCOL_FAMILIES[protocol]]["color"],
        "marker": overlay_marker,
        "linestyle": "None",
        "markersize": 0.95 if compact else 1.45,
        "markeredgewidth": 0.45 if compact else 0.68,
        "markerfacecolor": FAMILY_STYLES[PROTOCOL_FAMILIES[protocol]]["color"],
        "clip_on": False,
        "label": "_nolegend_",
    }


def plot_protocol(ax, iops_k, values, protocol, compact=False, connect=True):
    style = plot_style(protocol, compact=compact)
    line_style = {
        "color": style["color"],
        "linestyle": style["linestyle"],
        "linewidth": style["linewidth"],
        "alpha": LINE_ALPHA,
        "zorder": 2,
    }
    marker_style = dict(style)
    marker_style["linestyle"] = "None"
    marker_style["zorder"] = 4
    if connect:
        ax.plot(iops_k, values, **line_style)
    ax.plot(iops_k, values, **marker_style)
    overlay = overlay_style(protocol, compact=compact)
    if overlay:
        overlay["zorder"] = marker_style["zorder"]
        ax.plot(iops_k, values, **overlay)


def legend_handle(protocol, connect=True):
    style = plot_style(protocol)
    base = Line2D(
        [0],
        [0],
        color=style["color"],
        marker=style["marker"],
        linestyle=style["linestyle"] if connect else "None",
        linewidth=style["linewidth"],
        markersize=style["markersize"],
        markeredgewidth=style["markeredgewidth"],
        markeredgecolor=style["markeredgecolor"],
        markerfacecolor="white",
        fillstyle="full",
    )
    overlay = overlay_style(protocol)
    if not overlay:
        return base
    inner = Line2D(
        [0],
        [0],
        color=overlay["color"],
        marker=overlay["marker"],
        linestyle="None",
        markersize=overlay["markersize"],
        markeredgewidth=overlay["markeredgewidth"],
        markerfacecolor=overlay["markerfacecolor"],
    )
    return (base, inner)


def plot_dual_panel(rows, output):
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
    ax_latency = fig.add_axes([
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

    max_iops_k = 0.0
    max_latency_us = 0.0
    max_cpu_avg = 0.0

    for protocol in PROTOCOL_ORDER:
        points = protocol_points(rows, protocol)
        iops_k = [r["iops"] / 1000.0 for r in points]
        latency_us = [r["clat_p99_us"] for r in points]
        cpu_avg = [r["cpu_avg_percent"] for r in points]
        max_iops_k = max(max_iops_k, max(iops_k, default=0.0))
        max_latency_us = max(max_latency_us, max(latency_us, default=0.0))
        max_cpu_avg = max(max_cpu_avg, max(cpu_avg, default=0.0))

        plot_protocol(ax_latency, iops_k, latency_us, protocol)
        plot_protocol(ax_cpu, iops_k, cpu_avg, protocol)

    ax_latency.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_latency.set_ylabel("p99 Latency (us)", labelpad=1.0)
    ax_latency.set_xlim(0, max_iops_k * 1.08)
    ax_latency.set_ylim(0, max_latency_us * 1.12)
    style_axis(ax_latency)
    ax_latency.xaxis.set_major_locator(MaxNLocator(nbins=5))

    ax_cpu.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_cpu.set_ylabel("Server CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_xlim(0, max_iops_k * 1.08)
    ax_cpu.set_ylim(0, max_cpu_avg * 1.14 if max_cpu_avg > 0 else 1)
    style_axis(ax_cpu)
    ax_cpu.xaxis.set_major_locator(MaxNLocator(nbins=5))

    fig.text(
        0.5,
        0.045,
        "(a) Comparison of various block protocols",
        ha="center",
        va="bottom",
        fontsize=PLOT_FONT_SIZE,
        fontweight="normal",
    )

    handles = [legend_handle(protocol) for protocol in PROTOCOL_ORDER]
    labels = [PROTOCOL_LABELS[protocol] for protocol in PROTOCOL_ORDER]
    fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / fig_h),
        ncol=3,
        frameon=False,
        columnspacing=0.82,
        handlelength=1.38,
        handletextpad=0.28,
        labelspacing=0.0,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )
    fig.savefig(output, bbox_inches="tight", pad_inches=0.01)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--run-id", default=None)
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--metrics-csv", default=None)
    parser.add_argument("--output-id", default=None)
    parser.add_argument("--summarize-only", action="store_true")
    args = parser.parse_args()

    if not args.run_id and not args.metrics_csv:
        parser.error("--run-id or --metrics-csv is required")

    repo = Path(args.repo_root)
    exp = "02_motivation_nvmf"
    output_id = args.output_id or args.run_id or "paper_current"
    figure_dir = repo / "plot" / "evaluation" / exp / "figures" / output_id
    table_dir = repo / "plot" / "evaluation" / exp / "tables" / output_id

    if args.metrics_csv:
        combined = read_combined_csv(Path(args.metrics_csv))
        write_csv(table_dir / "combined_metrics.csv", combined)
        if not args.summarize_only:
            plot_dual_panel(combined, figure_dir / "motivation2_2_block_protocols.pdf")
        print(f"metrics={Path(args.metrics_csv)}")
        print(f"table={table_dir / 'combined_metrics.csv'}")
        if not args.summarize_only:
            print(f"figure={figure_dir / 'motivation2_2_block_protocols.pdf'}")
        return

    raw_root = repo / "data" / "evaluation" / exp / "raw" / args.run_id / "fio_protocols"
    normalized_dir = repo / "data" / "evaluation" / exp / "normalized" / args.run_id
    metrics_dir = repo / "data" / "evaluation" / exp / "metrics" / args.run_id

    fio_rows, cpu_rows = summarize(raw_root)
    combined = join_rows(fio_rows, cpu_rows)
    write_csv(normalized_dir / "fio_metrics.csv", fio_rows)
    write_csv(normalized_dir / "cpu_metrics.csv", cpu_rows)
    write_csv(metrics_dir / "combined_metrics.csv", combined)
    write_csv(table_dir / "combined_metrics.csv", combined)

    if not args.summarize_only:
        plot_dual_panel(combined, figure_dir / "motivation2_2_block_protocols.pdf")

    print(f"fio_rows={len(fio_rows)} cpu_rows={len(cpu_rows)}")
    print(f"metrics={metrics_dir / 'combined_metrics.csv'}")
    if not args.summarize_only:
        print(f"figure={figure_dir / 'motivation2_2_block_protocols.pdf'}")


if __name__ == "__main__":
    main()
