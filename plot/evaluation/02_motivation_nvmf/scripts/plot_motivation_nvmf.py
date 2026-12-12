#!/usr/bin/env python3

import argparse
import importlib.util
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.ticker import MaxNLocator


FIG_H = 2.68
AX_W = 1.32
AX_BOTTOM = 0.70
AX_LEFT = 0.52
AX_GAP = 0.50
AX_RIGHT = 0.28
PLOTTED_THREADS = {1, 2, 4, 8}
THREAD_COUNTS = tuple(sorted(PLOTTED_THREADS))
THREAD_MARKER_SCALE = 1.18
THREAD_AUX_FONT_SIZE = 10.0
THREAD_YLABEL_X = -0.21


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load module from {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def plot_experiment_02(plot02, rows: list[dict], ax_latency, ax_cpu):
    max_iops_k = 0.0
    max_latency_us = 0.0
    max_cpu_avg = 0.0

    for protocol in plot02.PROTOCOL_ORDER:
        points = plot02.protocol_points(rows, protocol)
        points = [r for r in points if int(r["threads"]) in PLOTTED_THREADS]
        iops_k = [r["iops"] / 1000.0 for r in points]
        latency_us = [r["clat_mean_us"] for r in points]
        cpu_avg = [r["cpu_avg_percent"] for r in points]
        max_iops_k = max(max_iops_k, max(iops_k, default=0.0))
        max_latency_us = max(max_latency_us, max(latency_us, default=0.0))
        max_cpu_avg = max(max_cpu_avg, max(cpu_avg, default=0.0))

        plot02.plot_protocol(ax_latency, iops_k, latency_us, protocol)
        plot02.plot_protocol(ax_cpu, iops_k, cpu_avg, protocol)

    ax_latency.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_latency.set_ylabel("Avg Latency (us)", labelpad=1.0)
    ax_latency.set_xlim(0, max_iops_k * 1.08 if max_iops_k > 0 else 1)
    ax_latency.set_ylim(0, max_latency_us * 1.12 if max_latency_us > 0 else 1)
    ax_latency.xaxis.set_major_locator(MaxNLocator(nbins=5))
    plot02.style_axis(ax_latency)

    ax_cpu.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_cpu.set_ylabel("CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_xlim(0, max_iops_k * 1.08 if max_iops_k > 0 else 1)
    ax_cpu.set_ylim(0, max_cpu_avg * 1.14 if max_cpu_avg > 0 else 1)
    ax_cpu.xaxis.set_major_locator(MaxNLocator(nbins=5))
    plot02.style_axis(ax_cpu)


def plot_experiment_03(plot03, rows: list[dict], ax_latency, ax_cpu):
    max_kops = 0.0
    max_latency = 0.0
    max_cpu = 0.0

    for system in plot03.SYSTEM_ORDER:
        points = [r for r in rows if r["system"] == system]
        points = [r for r in points if int(r["thread_count"]) in PLOTTED_THREADS]
        points.sort(key=lambda r: int(r["thread_count"]))
        if not points:
            continue
        x = [float(r["throughput_ops_per_sec"]) / 1000.0 for r in points]
        y_lat = [float(r["latency_us"]) for r in points]
        y_cpu = [float(r["server_cpu_percent"]) for r in points]
        max_kops = max(max_kops, max(x, default=0.0))
        max_latency = max(max_latency, max(y_lat, default=0.0))
        max_cpu = max(max_cpu, max(y_cpu, default=0.0))
        plot03.plot_system(ax_latency, x, y_lat, system)
        plot03.plot_system(ax_cpu, x, y_cpu, system)

    ax_latency.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_latency.set_ylabel("Avg Latency (us)", labelpad=1.0)
    ax_latency.set_xlim(0, max_kops * 1.08 if max_kops > 0 else 1)
    ax_latency.set_ylim(0, max_latency * 1.12 if max_latency > 0 else 1)
    ax_latency.xaxis.set_major_locator(MaxNLocator(nbins=5))
    plot03.style_axis(ax_latency)

    ax_cpu.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    ax_cpu.set_ylabel("CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_xlim(0, max_kops * 1.08 if max_kops > 0 else 1)
    ax_cpu.set_ylim(0, max_cpu * 1.14 if max_cpu > 0 else 1)
    ax_cpu.xaxis.set_major_locator(MaxNLocator(nbins=5))
    plot03.style_axis(ax_cpu)


def method_series_layout(
    series_order,
    transport_by_series,
    point_step=0.11,
    method_gap=0.10,
    transport_gap=0.32,
):
    layout = {}
    transport_centers = []
    cursor = 0.0
    for transport_index, transport in enumerate(("tcp", "rdma")):
        series_group = [
            series
            for series in series_order
            if transport_by_series[series].lower() == transport
        ]
        group_start = cursor
        for series_index, series in enumerate(series_group):
            layout[series] = {
                thread: cursor + (point_index * point_step)
                for point_index, thread in enumerate(THREAD_COUNTS)
            }
            cursor += point_step * (len(THREAD_COUNTS) - 1)
            if series_index < len(series_group) - 1:
                cursor += method_gap
        transport_centers.append((group_start + cursor) / 2.0)
        if transport_index == 0:
            cursor += transport_gap
    return layout, transport_centers, (-0.08, cursor + 0.08)


def configure_method_axis(ax, transport_centers, x_limits):
    ax.set_xlim(*x_limits)
    ax.set_xticks(transport_centers)
    ax.set_xticklabels(["TCP", "RDMA"])


def style_thread_axis(ax, ylabel_y=0.5):
    ax.tick_params(axis="both", which="major", labelsize=THREAD_AUX_FONT_SIZE)
    ax.yaxis.label.set_size(THREAD_AUX_FONT_SIZE)
    ax.yaxis.set_label_coords(THREAD_YLABEL_X, ylabel_y)


def plot_method_series(ax, x, y, style, overlay=None, marker_scale=1.0):
    ax.plot(
        x,
        y,
        color=style["color"],
        linestyle=style["linestyle"],
        linewidth=style["linewidth"],
        alpha=0.58,
        zorder=2,
    )
    marker_style = dict(style)
    marker_style.update(
        {
            "linestyle": "None",
            "label": "_nolegend_",
            "markersize": style["markersize"] * marker_scale,
            "markeredgewidth": style["markeredgewidth"] * marker_scale,
            "markerfacecolor": "white",
            "zorder": 4,
        }
    )
    ax.plot(x, y, **marker_style)
    if overlay:
        overlay_style = dict(overlay)
        overlay_style.update(
            {
                "markersize": overlay["markersize"] * marker_scale,
                "markeredgewidth": overlay["markeredgewidth"] * marker_scale,
                "zorder": 4,
            }
        )
        ax.plot(x, y, **overlay_style)


def plot_experiment_02_threads(plot02, rows: list[dict], ax_throughput, ax_cpu):
    max_iops_k = 0.0
    max_cpu_avg = 0.0

    layout, transport_centers, x_limits = method_series_layout(
        plot02.PROTOCOL_ORDER, plot02.NETWORK_TYPES
    )
    for protocol in plot02.PROTOCOL_ORDER:
        points = plot02.protocol_points(rows, protocol)
        points = [r for r in points if int(r["threads"]) in PLOTTED_THREADS]
        x = [layout[protocol][int(r["threads"])] for r in points]
        iops_k = [r["iops"] / 1000.0 for r in points]
        cpu_avg = [r["cpu_avg_percent"] for r in points]
        max_iops_k = max(max_iops_k, max(iops_k, default=0.0))
        max_cpu_avg = max(max_cpu_avg, max(cpu_avg, default=0.0))

        style = plot02.plot_style(protocol, compact=True)
        overlay = plot02.overlay_style(protocol, compact=True)
        plot_method_series(
            ax_throughput,
            x,
            iops_k,
            style,
            overlay=overlay,
            marker_scale=THREAD_MARKER_SCALE,
        )
        plot_method_series(
            ax_cpu,
            x,
            cpu_avg,
            style,
            overlay=overlay,
            marker_scale=THREAD_MARKER_SCALE,
        )

    ax_throughput.set_ylabel("Throughput (KOPS)", labelpad=1.0)
    ax_throughput.set_ylim(0, max_iops_k * 1.12 if max_iops_k > 0 else 1)
    configure_method_axis(ax_throughput, transport_centers, x_limits)
    plot02.style_axis(ax_throughput)
    style_thread_axis(ax_throughput, ylabel_y=0.46)

    ax_cpu.set_ylabel("CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_ylim(0, max_cpu_avg * 1.14 if max_cpu_avg > 0 else 1)
    configure_method_axis(ax_cpu, transport_centers, x_limits)
    plot02.style_axis(ax_cpu)
    style_thread_axis(ax_cpu)


def plot_experiment_03_threads(plot03, rows: list[dict], ax_throughput, ax_cpu):
    max_kops = 0.0
    max_cpu = 0.0

    layout, transport_centers, x_limits = method_series_layout(
        plot03.SYSTEM_ORDER, plot03.SYSTEM_TRANSPORTS
    )
    for system in plot03.SYSTEM_ORDER:
        points = [r for r in rows if r["system"] == system]
        points = [r for r in points if int(r["thread_count"]) in PLOTTED_THREADS]
        points.sort(key=lambda r: int(r["thread_count"]))
        if not points:
            continue
        x = [layout[system][int(r["thread_count"])] for r in points]
        throughput = [float(r["throughput_ops_per_sec"]) / 1000.0 for r in points]
        cpu = [float(r["server_cpu_percent"]) for r in points]
        max_kops = max(max_kops, max(throughput, default=0.0))
        max_cpu = max(max_cpu, max(cpu, default=0.0))

        marker_scale = THREAD_MARKER_SCALE * (
            1.25 if system.startswith("rpc_kv_") else 1.0
        )
        style = plot03.plot_style(system, compact=True)
        overlay = plot03.overlay_style(system, compact=True)
        plot_method_series(
            ax_throughput,
            x,
            throughput,
            style,
            overlay=overlay,
            marker_scale=marker_scale,
        )
        plot_method_series(
            ax_cpu, x, cpu, style, overlay=overlay, marker_scale=marker_scale
        )

    ax_throughput.set_ylabel("Throughput (KOPS)", labelpad=1.0)
    ax_throughput.set_ylim(0, max_kops * 1.12 if max_kops > 0 else 1)
    configure_method_axis(ax_throughput, transport_centers, x_limits)
    plot03.style_axis(ax_throughput)
    style_thread_axis(ax_throughput, ylabel_y=0.46)

    ax_cpu.set_ylabel("CPU Usage (%)", labelpad=1.0)
    ax_cpu.set_ylim(0, max_cpu * 1.14 if max_cpu > 0 else 1)
    configure_method_axis(ax_cpu, transport_centers, x_limits)
    plot03.style_axis(ax_cpu)
    style_thread_axis(ax_cpu)


def add_shared_legend(
    fig,
    plot02,
    plot03,
    marker_only=False,
    rpc_marker_scale=1.0,
    font_size=None,
):
    handles = [
        plot02.legend_handle("iscsi_tcp", connect=not marker_only),
        plot02.legend_handle("iscsi_rdma", connect=not marker_only),
        plot02.legend_handle("nof_tcp", connect=not marker_only),
        plot02.legend_handle("nof_rdma", connect=not marker_only),
        plot02.legend_handle("spdk_nof_tcp", connect=not marker_only),
        plot02.legend_handle("spdk_nof_rdma", connect=not marker_only),
        plot03.legend_handle(
            "rpc_kv_tcp", connect=not marker_only, marker_scale=rpc_marker_scale
        ),
        plot03.legend_handle(
            "rpc_kv_rdma", connect=not marker_only, marker_scale=rpc_marker_scale
        ),
    ]
    labels = [
        plot02.PROTOCOL_LABELS["iscsi_tcp"],
        plot02.PROTOCOL_LABELS["iscsi_rdma"],
        plot02.PROTOCOL_LABELS["nof_tcp"],
        plot02.PROTOCOL_LABELS["nof_rdma"],
        plot02.PROTOCOL_LABELS["spdk_nof_tcp"],
        plot02.PROTOCOL_LABELS["spdk_nof_rdma"],
        plot03.SYSTEM_LABELS["rpc_kv_tcp"],
        plot03.SYSTEM_LABELS["rpc_kv_rdma"],
    ]

    ax_h = AX_W * plot02.PANEL_BOX_ASPECT
    legend_bottom = AX_BOTTOM + ax_h + 0.045
    legend = fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / FIG_H),
        ncol=4,
        frameon=False,
        columnspacing=0.30,
        handlelength=0.90 if marker_only else 1.24,
        handletextpad=0.28,
        labelspacing=0.0,
        borderpad=0.0,
        borderaxespad=0.0,
        fontsize=font_size or plot02.PLOT_FONT_SIZE,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )


def plot_combined(repo: Path, metrics_02: Path, metrics_03: Path, output: Path, view: str):
    plot02 = load_module(
        "plot_block_protocols",
        repo / "plot/evaluation/02_motivation_nvmf/scripts/plot_block_protocols.py",
    )
    plot03 = load_module(
        "plot_block_vs_kv_write",
        repo / "plot/evaluation/02_motivation_nvmf/block_vs_kv_write/scripts/plot_block_vs_kv_write.py",
    )

    rows_02 = plot02.read_combined_csv(metrics_02)
    rows_03 = plot03.read_csv(metrics_03)

    output.parent.mkdir(parents=True, exist_ok=True)
    for png in output.parent.glob("*.png"):
        png.unlink()

    fig_w = AX_LEFT + (AX_W * 4) + (AX_GAP * 3) + AX_RIGHT
    fig = plt.figure(figsize=(fig_w, FIG_H))
    ax_h = AX_W * plot02.PANEL_BOX_ASPECT
    ax02_lat_x = AX_LEFT
    ax02_cpu_x = ax02_lat_x + AX_W + AX_GAP
    ax03_lat_x = ax02_cpu_x + AX_W + AX_GAP
    ax03_cpu_x = ax03_lat_x + AX_W + AX_GAP
    ax02_lat = fig.add_axes([ax02_lat_x / fig_w, AX_BOTTOM / FIG_H, AX_W / fig_w, ax_h / FIG_H])
    ax02_cpu = fig.add_axes([
        ax02_cpu_x / fig_w,
        AX_BOTTOM / FIG_H,
        AX_W / fig_w,
        ax_h / FIG_H,
    ])
    ax03_lat = fig.add_axes([ax03_lat_x / fig_w, AX_BOTTOM / FIG_H, AX_W / fig_w, ax_h / FIG_H])
    ax03_cpu = fig.add_axes([
        ax03_cpu_x / fig_w,
        AX_BOTTOM / FIG_H,
        AX_W / fig_w,
        ax_h / FIG_H,
    ])

    if view == "threads":
        plot_experiment_02_threads(plot02, rows_02, ax02_lat, ax02_cpu)
        plot_experiment_03_threads(plot03, rows_03, ax03_lat, ax03_cpu)
    else:
        plot_experiment_02(plot02, rows_02, ax02_lat, ax02_cpu)
        plot_experiment_03(plot03, rows_03, ax03_lat, ax03_cpu)

    title_y = 0.13 if view == "threads" else 0.065
    fig.text(
        ((ax02_lat_x + ax02_cpu_x + AX_W) / 2) / fig_w,
        title_y,
        "(a) Comparison of various block protocols",
        ha="center",
        va="bottom",
        fontsize=plot02.PLOT_FONT_SIZE,
        fontweight="normal",
    )
    fig.text(
        ((ax03_lat_x + ax03_cpu_x + AX_W) / 2) / fig_w,
        title_y,
        "(b) Block-based vs. RPC-based KV replication",
        ha="center",
        va="bottom",
        fontsize=plot02.PLOT_FONT_SIZE,
        fontweight="normal",
    )
    add_shared_legend(
        fig,
        plot02,
        plot03,
        rpc_marker_scale=1.25 if view == "threads" else 1.0,
        font_size=THREAD_AUX_FONT_SIZE if view == "threads" else plot02.PLOT_FONT_SIZE,
    )

    fig.savefig(output, bbox_inches="tight", pad_inches=0.01)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--output-id", default="paper_current")
    parser.add_argument("--metrics-02", default=None)
    parser.add_argument("--metrics-03", default=None)
    parser.add_argument("--output", default=None)
    parser.add_argument("--view", choices=("latency", "threads"), default="threads")
    args = parser.parse_args()

    repo = Path(args.repo_root).resolve()
    metrics_02 = Path(args.metrics_02) if args.metrics_02 else (
        repo / "data/evaluation/02_motivation_nvmf/paper_current/combined_metrics.csv"
    )
    metrics_03 = Path(args.metrics_03) if args.metrics_03 else (
        repo / "data/evaluation/02_motivation_nvmf/paper_current/block_vs_kv_combined_metrics.csv"
    )
    output_name = "motivation_nvmf.pdf" if args.view == "threads" else "motivation_nvmf_latency.pdf"
    output = Path(args.output) if args.output else (
        repo
        / "plot/evaluation/02_motivation_nvmf/figures"
        / args.output_id
        / output_name
    )
    plot_combined(repo, metrics_02, metrics_03, output, args.view)
    print(f"figure={output}")


if __name__ == "__main__":
    main()
