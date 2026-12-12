#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


YCSB_ORDER = ["load", "workloada", "workloadb", "workloadc", "workloadd", "workloadf"]
YCSB_LABELS = {
    "load": "Load",
    "workloada": "A",
    "workloadb": "B",
    "workloadc": "C",
    "workloadd": "D",
    "workloadf": "F",
}
TWITTER_ORDER = ["cluster12", "cluster15", "cluster19", "cluster27", "cluster31"]
TWITTER_LABELS = {
    "cluster12": "C12",
    "cluster15": "C15",
    "cluster19": "C19",
    "cluster27": "C27",
    "cluster31": "C31",
}
RF_ORDER = [2, 3]

TCP_METHODS = ["Cassandra", "DEPART", "RubbleDB", "NoFDB TCP"]
RDMA_METHODS = ["RPC-rep", "ext4 rep-bdev", "BlobFS rep-bdev", "NoFDB RDMA"]
METHOD_ORDER = TCP_METHODS + RDMA_METHODS
LEGEND_ORDER = [
    "Cassandra",
    "RPC-rep",
    "DEPART",
    "RubbleDB",
    "ext4 rep-bdev",
    "BlobFS rep-bdev",
    "NoFDB TCP",
    "NoFDB RDMA",
]
METHOD_LABELS = {
    "Cassandra": "Cassandra",
    "DEPART": "DEPART",
    "RubbleDB": "RubbleDB",
    "RPC-rep": "RPC-rep",
    "ext4 rep-bdev": "RocksDB ext4/rep-bdev",
    "BlobFS rep-bdev": "RocksDB BlobFS/rep-bdev",
    "NoFDB TCP": "NoFDB TCP",
    "NoFDB RDMA": "NoFDB RDMA",
}

METHOD_STYLES = {
    "Cassandra": {"color": "#5F6F7D", "marker": "o", "overlay_marker": None},
    "DEPART": {"color": "#2E8B57", "marker": "s", "overlay_marker": None},
    "RubbleDB": {"color": "#7A4FA3", "marker": "h", "overlay_marker": None},
    "NoFDB TCP": {"color": "#0B63A5", "marker": "D", "overlay_marker": None},
    "RPC-rep": {"color": "#B3342B", "marker": "p", "overlay_marker": "o"},
    "ext4 rep-bdev": {"color": "#8C6D31", "marker": "X", "overlay_marker": "o"},
    "BlobFS rep-bdev": {"color": "#D17A22", "marker": "P", "overlay_marker": "o"},
    "NoFDB RDMA": {"color": "#0B63A5", "marker": "D", "overlay_marker": "o"},
}

FONT_SIZE = 10.8
FIG_W = 7.34
FIG_H = 2.34
AX_LEFT = 0.54
AX_RIGHT = 0.10
AX_GAP = 0.40
AX_BOTTOM = 0.50
AX_H = 1.10
MARKER_SIZE = 4.55
OVERLAY_MARKER_SIZE = 1.35
X_EDGE_PAD = 0.62


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def to_float(value: str) -> float:
    if value in {"", "NA", "nan", "-nan"}:
        return math.nan
    return float(value)


def validate_status(row: dict[str, str], path: Path) -> None:
    status = row.get("cpu_status", "")
    if status not in {"ok", "ok_no_replicator_cpu"}:
        raise SystemExit(f"bad cpu_status={status!r} in {path}: {row}")
    value = to_float(row.get("cpu_efficiency_kops_per_core", "NA"))
    if not math.isfinite(value):
        raise SystemExit(f"bad cpu_efficiency_kops_per_core in {path}: {row}")


def normalize_ycsb(path: Path) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for row in read_rows(path):
        validate_status(row, path)
        workload = row["workload"]
        if workload not in YCSB_ORDER:
            continue
        rows.append({
            "source_experiment": "06_ycsb",
            "workload_family": "YCSB",
            "transport": row["transport"],
            "method": row["method"],
            "replication_factor": row["replication_factor"],
            "workload": workload,
            "workload_label": YCSB_LABELS[workload],
            "throughput_kops": row["throughput_kops"],
            "avg_cpu_cores": row["avg_cpu_cores"],
            "server_count": row.get("server_count", "NA"),
            "avg_cpu_cores_per_server": row.get("avg_cpu_cores_per_server", "NA"),
            "cpu_efficiency_kops_per_core": row["cpu_efficiency_kops_per_core"],
            "cpu_status": row["cpu_status"],
            "cpu_correction_status": row.get("cpu_correction_status", ""),
            "cpu_correction_detail": row.get("cpu_correction_detail", ""),
            "source_run_id": row["source_run_id"],
            "source_path": row["source_path"],
        })
    return rows


def normalize_twitter(path: Path) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for row in read_rows(path):
        validate_status(row, path)
        trace = row["trace"]
        if trace not in TWITTER_ORDER:
            continue
        rows.append({
            "source_experiment": "07_twitter",
            "workload_family": "Twitter",
            "transport": row["transport"],
            "method": row["method"],
            "replication_factor": row["replication_factor"],
            "workload": trace,
            "workload_label": TWITTER_LABELS[trace],
            "throughput_kops": row["throughput_kops"],
            "avg_cpu_cores": row["avg_cpu_cores"],
            "server_count": row.get("server_count", "NA"),
            "avg_cpu_cores_per_server": row.get("avg_cpu_cores_per_server", "NA"),
            "cpu_efficiency_kops_per_core": row["cpu_efficiency_kops_per_core"],
            "cpu_status": row["cpu_status"],
            "cpu_correction_status": row.get("cpu_correction_status", ""),
            "cpu_correction_detail": row.get("cpu_correction_detail", ""),
            "source_run_id": row["source_run_id"],
            "source_path": row["source_path"],
        })
    return rows


def require_complete(rows: list[dict[str, str]], family: str, workloads: list[str]) -> None:
    seen = {
        (row["method"], int(row["replication_factor"]), row["workload"])
        for row in rows
        if row["workload_family"] == family
    }
    missing: list[str] = []
    for method in METHOD_ORDER:
        for rf in RF_ORDER:
            for workload in workloads:
                if (method, rf, workload) not in seen:
                    missing.append(f"{family}:{method}:RF{rf}:{workload}")
    if missing:
        raise SystemExit("missing derived points:\n" + "\n".join(missing[:20]))


def write_derived(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "source_experiment",
        "workload_family",
        "transport",
        "method",
        "replication_factor",
        "workload",
        "workload_label",
        "throughput_kops",
        "avg_cpu_cores",
        "server_count",
        "avg_cpu_cores_per_server",
        "cpu_efficiency_kops_per_core",
        "cpu_status",
        "cpu_correction_status",
        "cpu_correction_detail",
        "source_run_id",
        "source_path",
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, delimiter="\t")
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def x_positions(order: list[str], labels: dict[str, str]) -> tuple[list[float], list[str], dict[tuple[int, str], float], float]:
    centers: list[float] = []
    tick_labels: list[str] = []
    mapping: dict[tuple[int, str], float] = {}
    rf_gap = 0.72
    for rf_idx, rf in enumerate(RF_ORDER):
        base = rf_idx * (len(order) + rf_gap)
        for idx, workload in enumerate(order):
            x = base + idx
            centers.append(x)
            tick_labels.append(labels[workload])
            mapping[(rf, workload)] = x
    separator = len(order) - 0.5 + rf_gap / 2.0
    return centers, tick_labels, mapping, separator


def build_index(rows: list[dict[str, str]], family: str) -> dict[tuple[str, int, str], float]:
    indexed: dict[tuple[str, int, str], float] = {}
    for row in rows:
        if row["workload_family"] != family:
            continue
        indexed[
            (
                row["method"],
                int(row["replication_factor"]),
                row["workload"],
            )
        ] = to_float(row["cpu_efficiency_kops_per_core"])
    return indexed


def draw_subplot(
    ax,
    rows: list[dict[str, str]],
    family: str,
    order: list[str],
    labels: dict[str, str],
    title: str,
    ymax: float,
    y_label: bool,
) -> None:
    centers, tick_labels, mapping, separator = x_positions(order, labels)
    indexed = build_index(rows, family)
    point_width = 0.64
    offsets = [
        (idx - (len(METHOD_ORDER) - 1) / 2.0) * point_width / (len(METHOD_ORDER) - 1)
        for idx in range(len(METHOD_ORDER))
    ]

    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, axis="y", which="major", color="#e4e4e4", linewidth=0.48)
    ax.set_axisbelow(True)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="x", which="major", pad=1.3, length=2.5)
    ax.tick_params(axis="y", which="major", pad=1.5, length=3.0)
    ax.set_ylabel("CPU Efficiency" if y_label else "", labelpad=1.0)
    ax.set_xlim(min(centers) - X_EDGE_PAD, max(centers) + X_EDGE_PAD)
    ax.set_ylim(0, ymax)
    ax.set_xticks(centers)
    ax.set_xticklabels(tick_labels)

    for method, offset in zip(METHOD_ORDER, offsets):
        style = METHOD_STYLES[method]
        xs: list[float] = []
        ys: list[float] = []
        for rf in RF_ORDER:
            for workload in order:
                xs.append(mapping[(rf, workload)] + offset)
                ys.append(indexed[(method, rf, workload)])
        ax.plot(
            xs,
            ys,
            color=style["color"],
            linestyle="None",
            marker=style["marker"],
            markersize=MARKER_SIZE,
            markerfacecolor="white",
            markeredgecolor=style["color"],
            markeredgewidth=1.0,
            zorder=3,
        )
        if style["overlay_marker"]:
            ax.plot(
                xs,
                ys,
                color=style["color"],
                linestyle="None",
                marker=style["overlay_marker"],
                markersize=OVERLAY_MARKER_SIZE,
                markerfacecolor=style["color"],
                markeredgecolor=style["color"],
                markeredgewidth=0.58,
                zorder=3.2,
            )

    ax.plot(
        [separator, separator],
        [-0.25, -0.02],
        color="#cfcfcf",
        linewidth=0.7,
        transform=ax.get_xaxis_transform(),
        clip_on=False,
        zorder=4,
    )
    rf2_center = sum(mapping[(2, workload)] for workload in order) / len(order)
    rf3_center = sum(mapping[(3, workload)] for workload in order) / len(order)
    ax.text(rf2_center, -0.215, "RF=2", ha="center", va="top", transform=ax.get_xaxis_transform())
    ax.text(rf3_center, -0.215, "RF=3", ha="center", va="top", transform=ax.get_xaxis_transform())
    ax.text(
        0.5,
        -0.34,
        title,
        ha="center",
        va="top",
        transform=ax.transAxes,
        clip_on=False,
        fontsize=FONT_SIZE,
        fontweight="normal",
    )


def legend_handles(methods: list[str]) -> list[Line2D]:
    handles: list[Line2D | tuple[Line2D, Line2D]] = []
    for method in methods:
        style = METHOD_STYLES[method]
        base = Line2D(
            [0],
            [0],
            color=style["color"],
            linestyle="None",
            marker=style["marker"],
            markersize=MARKER_SIZE,
            markerfacecolor="white",
            markeredgecolor=style["color"],
            markeredgewidth=1.0,
        )
        if not style["overlay_marker"]:
            handles.append(base)
            continue
        inner = Line2D(
            [0],
            [0],
            color=style["color"],
            linestyle="None",
            marker=style["overlay_marker"],
            markersize=OVERLAY_MARKER_SIZE,
            markerfacecolor=style["color"],
            markeredgecolor=style["color"],
            markeredgewidth=0.58,
        )
        handles.append((base, inner))
    return handles


def configure_matplotlib() -> None:
    plt.rcParams.update({
        "figure.dpi": 150,
        "savefig.dpi": 300,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "font.family": "serif",
        "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
        "font.size": FONT_SIZE,
        "axes.labelsize": FONT_SIZE,
        "axes.titlesize": FONT_SIZE,
        "legend.fontsize": FONT_SIZE,
        "xtick.labelsize": FONT_SIZE,
        "ytick.labelsize": FONT_SIZE,
        "axes.linewidth": 0.8,
        "xtick.major.width": 0.75,
        "ytick.major.width": 0.75,
        "xtick.direction": "out",
        "ytick.direction": "out",
    })


def plot(rows: list[dict[str, str]], output_path: Path) -> None:
    configure_matplotlib()
    output_path.parent.mkdir(parents=True, exist_ok=True)
    for png in output_path.parent.glob("*.png"):
        png.unlink()

    values = [to_float(row["cpu_efficiency_kops_per_core"]) for row in rows]
    ymax = max(value for value in values if math.isfinite(value)) * 1.13

    ax_w = (FIG_W - AX_LEFT - AX_RIGHT - AX_GAP) / 2.0
    fig = plt.figure(figsize=(FIG_W, FIG_H))
    ycsb_ax = fig.add_axes([AX_LEFT / FIG_W, AX_BOTTOM / FIG_H, ax_w / FIG_W, AX_H / FIG_H])
    twitter_ax = fig.add_axes([
        (AX_LEFT + ax_w + AX_GAP) / FIG_W,
        AX_BOTTOM / FIG_H,
        ax_w / FIG_W,
        AX_H / FIG_H,
    ])

    draw_subplot(
        ycsb_ax,
        rows,
        "YCSB",
        YCSB_ORDER,
        YCSB_LABELS,
        "(a) YCSB Workloads",
        ymax,
        y_label=True,
    )
    draw_subplot(
        twitter_ax,
        rows,
        "Twitter",
        TWITTER_ORDER,
        TWITTER_LABELS,
        "(b) Twitter Traces",
        ymax,
        y_label=False,
    )

    legend_ax = fig.add_axes([
        AX_LEFT / FIG_W,
        (AX_BOTTOM + AX_H + 0.025) / FIG_H,
        (FIG_W - AX_LEFT - AX_RIGHT) / FIG_W,
        0.34 / FIG_H,
    ])
    legend_ax.axis("off")
    legend_ax.legend(
        legend_handles(LEGEND_ORDER),
        [METHOD_LABELS[method] for method in LEGEND_ORDER],
        loc="lower center",
        bbox_to_anchor=(0.5, 0.0),
        ncol=4,
        frameon=False,
        handlelength=0.82,
        handletextpad=0.22,
        columnspacing=0.52,
        labelspacing=0.04,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )
    fig.savefig(output_path, bbox_inches="tight", pad_inches=0.03)
    plt.close(fig)
    print(f"figure={output_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    root = repo_root()
    parser.add_argument(
        "--ycsb-cpu-table",
        type=Path,
        default=root / "data/evaluation/06_ycsb_twitter_workloads/paper_current/ycsb_cpu_efficiency.tsv",
    )
    parser.add_argument(
        "--twitter-cpu-table",
        type=Path,
        default=root / "data/evaluation/07_twitter_trace_workloads/paper_current/twitter_cpu_efficiency.tsv",
    )
    parser.add_argument(
        "--derived-out",
        type=Path,
        default=root / "data/evaluation/08_workload_cpu_efficiency/paper_current/workload_cpu_efficiency.tsv",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=root / "plot/evaluation/08_workload_cpu_efficiency/figures/paper_current/workload_cpu_efficiency.pdf",
    )
    args = parser.parse_args()

    rows = normalize_ycsb(args.ycsb_cpu_table) + normalize_twitter(args.twitter_cpu_table)
    require_complete(rows, "YCSB", YCSB_ORDER)
    require_complete(rows, "Twitter", TWITTER_ORDER)
    family_order = {"YCSB": 0, "Twitter": 1}
    rows.sort(key=lambda row: (
        family_order[row["workload_family"]],
        METHOD_ORDER.index(row["method"]),
        int(row["replication_factor"]),
        (YCSB_ORDER if row["workload_family"] == "YCSB" else TWITTER_ORDER).index(row["workload"]),
    ))
    write_derived(args.derived_out, rows)
    print(f"derived={args.derived_out}")
    plot(rows, args.output)


if __name__ == "__main__":
    main()
