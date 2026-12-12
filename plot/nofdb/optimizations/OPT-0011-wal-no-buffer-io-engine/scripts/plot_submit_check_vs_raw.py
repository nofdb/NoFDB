#!/usr/bin/env python3

import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


SERIES_ORDER = [
    "raw_local",
    "raw_remote_avg",
    "blocking_rf3",
    "submit_check_w1",
    "submit_check_w2",
]

SERIES_LABELS = {
    "raw_local": "Raw Local",
    "raw_remote_avg": "Raw Remote Avg",
    "blocking_rf3": "Blocking RF=3",
    "submit_check_w1": "Submit/Check 1W",
    "submit_check_w2": "Submit/Check 2W",
}

SERIES_STYLES = {
    "raw_local": {
        "color": "#0B63A5",
        "marker": "D",
        "linestyle": "-",
        "overlay_marker": None,
        "zorder": 4,
    },
    "raw_remote_avg": {
        "color": "#287D72",
        "marker": "s",
        "linestyle": "-",
        "overlay_marker": None,
        "zorder": 5,
    },
    "blocking_rf3": {
        "color": "#6E6E6E",
        "marker": "X",
        "linestyle": (0, (1.2, 1.7)),
        "overlay_marker": None,
        "zorder": 3,
    },
    "submit_check_w1": {
        "color": "#B3342B",
        "marker": "p",
        "linestyle": "-",
        "overlay_marker": None,
        "zorder": 6,
    },
    "submit_check_w2": {
        "color": "#B3342B",
        "marker": "p",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": "o",
        "zorder": 7,
    },
}

PLOT_FONT_SIZE = 10.8
PANEL_BOX_ASPECT = 0.80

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


def as_float(value: str) -> float:
    return float(value) if value else math.nan


def read_blocking_metrics(path: Path) -> list[dict]:
    rows = []
    with path.open(newline="") as fh:
        for row in csv.DictReader(fh):
            if row["status"] != "ok" or row["pattern"] != "write":
                continue
            io_size = int(row["io_size"])
            qd = int(row["queue_depth"])
            rows.append({
                "source_run": "20260611_sync_io_r01_qd1_8",
                "series": row["group"],
                "io_size": io_size,
                "worker_queue_depth": qd,
                "workers": 1,
                "total_outstanding": qd,
                "iops": as_float(row["iops"]),
                "kops": as_float(row["iops"]) / 1000.0,
                "mib_s": as_float(row["mib_s"]),
                "avg_us": as_float(row["avg_us"]),
                "p99_us": as_float(row["p99_us"]),
                "p999_us": as_float(row["p999_us"]),
                "latency_scope": "single_histogram",
            })
    return rows


def read_submit_check_metrics(path: Path) -> list[dict]:
    rows = []
    with path.open(newline="") as fh:
        for row in csv.DictReader(fh):
            if row["status"] != "ok":
                continue
            workers = int(row["workers"])
            rows.append({
            "source_run": "20260612_submit_check_matrix_r01",
            "series": f"submit_check_w{workers}",
            "io_size": int(row["io_size"]),
            "worker_queue_depth": int(row["queue_depth"]),
            "workers": workers,
            "total_outstanding": int(row["queue_depth"]) * workers,
            "iops": as_float(row["iops"]),
                "kops": as_float(row["kops"]),
                "mib_s": as_float(row["mib_s"]),
                "avg_us": as_float(row["avg_us"]),
                "p99_us": as_float(row["p99_max_worker_us"]),
                "p999_us": as_float(row["p999_max_worker_us"]),
                "latency_scope": "max_per_worker_histogram",
            })
    return rows


def add_remote_average(rows: list[dict]) -> list[dict]:
    output = [
        normalize_series(row)
        for row in rows
        if row["series"] in {"raw_local", "sync_rf3"}
    ]

    grouped = defaultdict(list)
    for row in rows:
        if row["series"] in {"raw_remote1", "raw_remote2"}:
            grouped[(row["io_size"], row["total_outstanding"])].append(row)

    for (io_size, total_outstanding), remote_rows in grouped.items():
        output.append({
            "source_run": "20260611_sync_io_r01_qd1_8",
            "series": "raw_remote_avg",
            "io_size": io_size,
            "worker_queue_depth": total_outstanding,
            "workers": 1,
            "total_outstanding": total_outstanding,
            "iops": mean(remote_rows, "iops"),
            "kops": mean(remote_rows, "kops"),
            "mib_s": mean(remote_rows, "mib_s"),
            "avg_us": mean(remote_rows, "avg_us"),
            "p99_us": mean(remote_rows, "p99_us"),
            "p999_us": mean(remote_rows, "p999_us"),
            "iops_min": min(row["iops"] for row in remote_rows),
            "iops_max": max(row["iops"] for row in remote_rows),
            "kops_min": min(row["kops"] for row in remote_rows),
            "kops_max": max(row["kops"] for row in remote_rows),
            "p99_us_min": min(row["p99_us"] for row in remote_rows),
            "p99_us_max": max(row["p99_us"] for row in remote_rows),
            "latency_scope": "avg_remote_histograms",
        })

    return output


def normalize_series(row: dict) -> dict:
    out = dict(row)
    if out["series"] == "sync_rf3":
        out["series"] = "blocking_rf3"
    out.setdefault("iops_min", "")
    out.setdefault("iops_max", "")
    out.setdefault("kops_min", "")
    out.setdefault("kops_max", "")
    out.setdefault("p99_us_min", "")
    out.setdefault("p99_us_max", "")
    return out


def mean(rows: list[dict], key: str) -> float:
    return sum(row[key] for row in rows) / len(rows)


def build_combined_rows(blocking_rows: list[dict], submit_rows: list[dict]) -> list[dict]:
    combined = add_remote_average(blocking_rows)
    combined.extend(normalize_series(row) for row in submit_rows)
    combined = [row for row in combined if row["series"] in SERIES_ORDER]
    combined.sort(key=lambda row: (
        row["io_size"],
        SERIES_ORDER.index(row["series"]),
        row["total_outstanding"],
    ))
    return combined


def write_csv(path: Path, rows: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "source_run",
        "series",
        "io_size",
        "worker_queue_depth",
        "workers",
        "total_outstanding",
        "iops",
        "kops",
        "mib_s",
        "avg_us",
        "p99_us",
        "p999_us",
        "iops_min",
        "iops_max",
        "kops_min",
        "kops_max",
        "p99_us_min",
        "p99_us_max",
        "latency_scope",
    ]
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields)
        writer.writeheader()
        for row in rows:
            writer.writerow({field: row.get(field, "") for field in fields})


def read_combined_csv(path: Path) -> list[dict]:
    int_fields = {"io_size", "worker_queue_depth", "workers", "total_outstanding"}
    float_fields = {
        "iops",
        "kops",
        "mib_s",
        "avg_us",
        "p99_us",
        "p999_us",
        "iops_min",
        "iops_max",
        "kops_min",
        "kops_max",
        "p99_us_min",
        "p99_us_max",
    }
    rows = []
    with path.open(newline="") as fh:
        for row in csv.DictReader(fh):
            converted = {}
            for key, value in row.items():
                if key in int_fields:
                    converted[key] = int(value)
                elif key in float_fields:
                    converted[key] = float(value) if value else math.nan
                else:
                    converted[key] = value
            rows.append(converted)
    rows.sort(key=lambda row: (
        row["io_size"],
        SERIES_ORDER.index(row["series"]),
        row["total_outstanding"],
    ))
    return rows


def style_axis(ax):
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.set_box_aspect(PANEL_BOX_ASPECT)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="both", which="major", pad=1.6)


def plot_style(series: str) -> dict:
    base = SERIES_STYLES[series]
    color = base["color"]
    return {
        "color": color,
        "marker": base["marker"],
        "linestyle": base["linestyle"],
        "linewidth": 1.5,
        "markersize": 5.4,
        "markeredgewidth": 1.15,
        "markeredgecolor": color,
        "markerfacecolor": "white",
        "fillstyle": "full",
        "label": SERIES_LABELS[series],
    }


def overlay_style(series: str):
    marker = SERIES_STYLES[series]["overlay_marker"]
    if marker is None:
        return None
    color = SERIES_STYLES[series]["color"]
    return {
        "color": color,
        "marker": marker,
        "linestyle": "None",
        "markersize": 1.8,
        "markeredgewidth": 0.85,
        "markerfacecolor": color,
        "label": "_nolegend_",
    }


def legend_handle(series: str):
    style = plot_style(series)
    base = Line2D(
        [0],
        [0],
        color=style["color"],
        marker=style["marker"],
        linestyle=style["linestyle"],
        linewidth=style["linewidth"],
        markersize=style["markersize"],
        markeredgewidth=style["markeredgewidth"],
        markeredgecolor=style["markeredgecolor"],
        markerfacecolor="white",
        fillstyle="full",
    )
    overlay = overlay_style(series)
    if overlay is None:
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


def points_for(rows: list[dict], series: str, io_size: int) -> list[dict]:
    points = [row for row in rows if row["series"] == series and row["io_size"] == io_size]
    points.sort(key=lambda row: row["total_outstanding"])
    return points


def plot_line(ax, rows: list[dict], series: str, io_size: int, y_key: str, x_positions: dict[int, int]):
    points = points_for(rows, series, io_size)
    if not points:
        return []
    x = [x_positions[row["total_outstanding"]] for row in points]
    y = [row[y_key] for row in points]
    style = plot_style(series)
    style["zorder"] = SERIES_STYLES[series]["zorder"]
    ax.plot(x, y, **style)
    overlay = overlay_style(series)
    if overlay:
        overlay["zorder"] = style["zorder"]
        ax.plot(x, y, **overlay)
    return [row["total_outstanding"] for row in points]


def plot_remote_band(ax, rows: list[dict], io_size: int, y_key: str, x_positions: dict[int, int]):
    points = points_for(rows, "raw_remote_avg", io_size)
    if not points:
        return
    min_key = f"{y_key}_min"
    max_key = f"{y_key}_max"
    if min_key not in points[0] or math.isnan(points[0].get(min_key, math.nan)):
        return
    x = [x_positions[row["total_outstanding"]] for row in points]
    y_min = [row[min_key] for row in points]
    y_max = [row[max_key] for row in points]
    ax.fill_between(
        x,
        y_min,
        y_max,
        color=SERIES_STYLES["raw_remote_avg"]["color"],
        alpha=0.11,
        linewidth=0,
        zorder=1,
    )


def plot_combined(rows: list[dict], output: Path):
    output.parent.mkdir(parents=True, exist_ok=True)
    for png in output.parent.glob("*.png"):
        png.unlink()

    fig_w, fig_h = 5.48, 5.22
    ax_w = 1.88
    ax_h = ax_w * PANEL_BOX_ASPECT
    ax_left = 0.56
    ax_gap = 0.62
    ax_bottom = 0.93
    row_gap = 0.62
    legend_bottom = ax_bottom + ax_h * 2 + row_gap + 0.18

    fig = plt.figure(figsize=(fig_w, fig_h))
    axes = {}
    for col, io_size in enumerate([4096, 8192]):
        left = ax_left + col * (ax_w + ax_gap)
        axes[(io_size, "throughput")] = fig.add_axes([
            left / fig_w,
            (ax_bottom + ax_h + row_gap) / fig_h,
            ax_w / fig_w,
            ax_h / fig_h,
        ])
        axes[(io_size, "p99")] = fig.add_axes([
            left / fig_w,
            ax_bottom / fig_h,
            ax_w / fig_w,
            ax_h / fig_h,
        ])

    outstanding_labels = sorted({row["total_outstanding"] for row in rows})
    x_positions = {value: idx for idx, value in enumerate(outstanding_labels)}
    for io_size in [4096, 8192]:
        ax_thr = axes[(io_size, "throughput")]
        ax_p99 = axes[(io_size, "p99")]
        plot_remote_band(ax_thr, rows, io_size, "kops", x_positions)
        plot_remote_band(ax_p99, rows, io_size, "p99_us", x_positions)
        for series in SERIES_ORDER:
            plot_line(ax_thr, rows, series, io_size, "kops", x_positions)
            plot_line(ax_p99, rows, series, io_size, "p99_us", x_positions)

        for ax in [ax_thr, ax_p99]:
            style_axis(ax)
            ax.set_xticks(range(len(outstanding_labels)))
            ax.set_xticklabels([str(qd) for qd in outstanding_labels])
            ax.set_xlim(-0.15, len(outstanding_labels) - 0.85)

        ax_thr.set_title(f"{io_size // 1024} KiB Write", pad=2.0, fontweight="normal")

    for io_size in [4096, 8192]:
        max_kops = max(
            (row["kops"] for row in rows if row["io_size"] == io_size and row["series"] != "raw_parallel"),
            default=1,
        )
        max_p99 = max(
            (row["p99_us"] for row in rows if row["io_size"] == io_size and row["series"] != "raw_parallel"),
            default=1,
        )
        axes[(io_size, "throughput")].set_ylim(0, max_kops * 1.13)
        axes[(io_size, "p99")].set_ylim(0, max_p99 * 1.15)

    axes[(4096, "throughput")].set_ylabel("Throughput (KOPS)", labelpad=1.0)
    axes[(4096, "p99")].set_ylabel("P99 Latency (us)", labelpad=1.0)
    axes[(4096, "p99")].set_xlabel("Outstanding Requests", labelpad=1.0)
    axes[(8192, "p99")].set_xlabel("Outstanding Requests", labelpad=1.0)
    handles = [legend_handle(series) for series in SERIES_ORDER]
    labels = [SERIES_LABELS[series] for series in SERIES_ORDER]
    fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / fig_h),
        ncol=3,
        frameon=False,
        columnspacing=0.78,
        handlelength=1.38,
        handletextpad=0.28,
        labelspacing=0.08,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )

    fig.text(
        0.5,
        0.055,
        "(a) NoF submit/check compared with raw NVMe-oF",
        ha="center",
        va="bottom",
        fontsize=PLOT_FONT_SIZE,
        fontweight="normal",
    )

    fig.savefig(output, bbox_inches="tight", pad_inches=0.01)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--output-id", default="20260612_submit_check_vs_raw_r01")
    parser.add_argument("--blocking-run-id", default="20260611_sync_io_r01_qd1_8")
    parser.add_argument("--submit-run-id", default="20260612_submit_check_matrix_r01")
    parser.add_argument("--combined-csv", default=None)
    parser.add_argument("--summarize-only", action="store_true")
    args = parser.parse_args()

    repo = Path(args.repo_root)
    opt = "OPT-0011-wal-no-buffer-io-engine"
    table_dir = repo / "plot" / "nofdb" / "optimizations" / opt / "tables" / args.output_id
    figure_dir = repo / "plot" / "nofdb" / "optimizations" / opt / "figures" / args.output_id

    if args.combined_csv:
        combined_path = Path(args.combined_csv)
        rows = read_combined_csv(combined_path)
        write_csv(table_dir / "submit_check_vs_raw.csv", rows)
    else:
        blocking_path = repo / "data" / "nofdb" / "optimizations" / opt / "runs" / args.blocking_run_id / "metrics_summary.csv"
        submit_path = repo / "plot" / "nofdb" / "optimizations" / opt / "tables" / args.submit_run_id / "submit_check_matrix.csv"
        rows = build_combined_rows(
            read_blocking_metrics(blocking_path),
            read_submit_check_metrics(submit_path),
        )
        combined_path = table_dir / "submit_check_vs_raw.csv"
        write_csv(combined_path, rows)

    if not args.summarize_only:
        plot_combined(rows, figure_dir / "submit_check_vs_raw.pdf")

    print(f"rows={len(rows)}")
    print(f"table={combined_path}")
    if not args.summarize_only:
        print(f"figure={figure_dir / 'submit_check_vs_raw.pdf'}")


if __name__ == "__main__":
    main()
