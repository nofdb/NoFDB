#!/usr/bin/env python3

import argparse
import csv
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


SERIES_ORDER = [
    "raw_local",
    "raw_remote_avg",
    "raw_parallel",
    "sync_rf3",
]

SERIES_LABELS = {
    "raw_local": "Raw NVMe-oF Local",
    "raw_remote_avg": "Raw NVMe-oF Remote",
    "raw_parallel": "Raw NVMe-oF Parallel",
    "sync_rf3": "Sync RF=3",
}

SERIES_STYLES = {
    "raw_local": {
        "color": "#0B63A5",
        "marker": "D",
        "linestyle": "-",
        "overlay_marker": None,
    },
    "raw_remote_avg": {
        "color": "#1976B9",
        "marker": "s",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": None,
    },
    "raw_parallel": {
        "color": "#084C83",
        "marker": "^",
        "linestyle": (0, (1.2, 1.7)),
        "overlay_marker": None,
    },
    "sync_rf3": {
        "color": "#B3342B",
        "marker": "p",
        "linestyle": "-",
        "overlay_marker": "o",
    },
}

PLOT_FONT_SIZE = 10.8
PANEL_BOX_ASPECT = 0.80

FIG_H = 2.68
AX_W = 1.88
AX_BOTTOM = 0.69
AX_LEFT = 0.56
AX_GAP = 0.62
AX_RIGHT = 0.54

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


def read_metrics(path: Path) -> list[dict]:
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def write_csv(path: Path, rows: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "series",
        "pattern",
        "io_size",
        "queue_depth",
        "iops",
        "kops",
        "avg_us",
        "p99_us",
        "source_groups",
    ]
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def aggregate_rows(rows: list[dict]) -> list[dict]:
    grouped = defaultdict(list)
    for row in rows:
        if row["status"] != "ok":
            continue
        key = (row["group"], row["pattern"], int(row["io_size"]), int(row["queue_depth"]))
        grouped[key].append(row)

    output = []
    for pattern in ["write", "read"]:
        for io_size in [4096, 8192]:
            for qd in [1, 2, 4, 8]:
                for series in ["raw_local", "raw_parallel", "sync_rf3"]:
                    source = grouped.get((series, pattern, io_size, qd), [])
                    if not source:
                        continue
                    row = source[0]
                    output.append(make_plot_row(series, pattern, io_size, qd, [row], series))

                remote = []
                for group in ["raw_remote1", "raw_remote2"]:
                    remote.extend(grouped.get((group, pattern, io_size, qd), []))
                if remote:
                    output.append(
                        make_plot_row(
                            "raw_remote_avg",
                            pattern,
                            io_size,
                            qd,
                            remote,
                            "raw_remote1+raw_remote2",
                        )
                    )
    output.sort(key=lambda r: (
        r["io_size"],
        0 if r["pattern"] == "write" else 1,
        SERIES_ORDER.index(r["series"]),
        r["queue_depth"],
    ))
    return output


def make_plot_row(series: str, pattern: str, io_size: int, qd: int, rows: list[dict], source: str) -> dict:
    iops = sum(float(r["iops"]) for r in rows) / len(rows)
    avg_us = sum(float(r["avg_us"]) for r in rows) / len(rows)
    p99_us = sum(float(r["p99_us"]) for r in rows) / len(rows)
    return {
        "series": series,
        "pattern": pattern,
        "io_size": io_size,
        "queue_depth": qd,
        "iops": iops,
        "kops": iops / 1000.0,
        "avg_us": avg_us,
        "p99_us": p99_us,
        "source_groups": source,
    }


def style_axis(ax):
    ax.grid(True, axis="y", color="#D9DEE6", linewidth=0.62)
    ax.grid(True, axis="x", color="#EEF1F4", linewidth=0.45)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.spines["left"].set_color("#333333")
    ax.spines["bottom"].set_color("#333333")
    ax.set_axisbelow(True)
    ax.set_box_aspect(PANEL_BOX_ASPECT)
    ax.xaxis.set_major_locator(MaxNLocator(nbins=5))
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


def plot_series(ax, points: list[dict], series: str):
    points = sorted(points, key=lambda r: r["queue_depth"])
    x = [float(r["kops"]) for r in points]
    y = [float(r["avg_us"]) for r in points]
    style = plot_style(series)
    style["zorder"] = 3 if series != "sync_rf3" else 4
    ax.plot(x, y, **style)
    overlay = overlay_style(series)
    if overlay:
        overlay["zorder"] = style["zorder"]
        ax.plot(x, y, **overlay)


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


def plot_rows(rows: list[dict], output: Path):
    output.parent.mkdir(parents=True, exist_ok=True)
    for png in output.parent.glob("*.png"):
        png.unlink()

    fig_w = AX_LEFT + (AX_W * 4) + (AX_GAP * 3) + AX_RIGHT
    ax_h = AX_W * PANEL_BOX_ASPECT
    legend_bottom = FIG_H - 0.24
    fig = plt.figure(figsize=(fig_w, FIG_H))

    panel_specs = [
        (4096, "write", "4 KiB Write"),
        (4096, "read", "4 KiB Read"),
        (8192, "write", "8 KiB Write"),
        (8192, "read", "8 KiB Read"),
    ]
    axes = []
    for idx, (io_size, pattern, title) in enumerate(panel_specs):
        ax_left = AX_LEFT + idx * (AX_W + AX_GAP)
        ax = fig.add_axes([ax_left / fig_w, AX_BOTTOM / FIG_H, AX_W / fig_w, ax_h / FIG_H])
        axes.append(ax)

        panel_rows = [r for r in rows if r["io_size"] == io_size and r["pattern"] == pattern]
        max_kops = max((float(r["kops"]) for r in panel_rows), default=1.0)
        max_avg = max((float(r["avg_us"]) for r in panel_rows), default=1.0)

        for series in SERIES_ORDER:
            points = [r for r in panel_rows if r["series"] == series]
            if points:
                plot_series(ax, points, series)

        ax.set_title(title, pad=2.0, fontweight="normal")
        ax.set_xlabel("Throughput (KOPS)", labelpad=1.0)
        ax.set_ylabel("Avg Latency (us)", labelpad=1.0)
        ax.set_xlim(0, max_kops * 1.10)
        ax.set_ylim(0, max_avg * 1.16)
        style_axis(ax)

    handles = [legend_handle(series) for series in SERIES_ORDER]
    labels = [SERIES_LABELS[series] for series in SERIES_ORDER]
    fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / FIG_H),
        ncol=4,
        frameon=False,
        columnspacing=0.56,
        handlelength=1.25,
        handletextpad=0.28,
        labelspacing=0.0,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )

    fig.text(
        0.5,
        0.032,
        "(c) Sync NoF I/O engine vs. raw NVMe-oF",
        ha="center",
        va="bottom",
        fontsize=PLOT_FONT_SIZE,
        fontweight="normal",
    )
    fig.savefig(output)
    plt.close(fig)


def main():
    repo = Path(__file__).resolve().parents[5]
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--metrics",
        type=Path,
        default=repo
        / "data/nofdb/optimizations/OPT-0011-wal-no-buffer-io-engine/runs/20260611_sync_io_r01_qd1_8/metrics_summary.csv",
    )
    parser.add_argument("--output-id", default="20260612_sync_io_r01")
    args = parser.parse_args()

    rows = aggregate_rows(read_metrics(args.metrics))
    plot_root = repo / "plot/nofdb/optimizations/OPT-0011-wal-no-buffer-io-engine"
    table_path = plot_root / "tables" / args.output_id / "sync_io_engine_compare.csv"
    figure_path = plot_root / "figures" / args.output_id / "sync_io_engine_compare.pdf"
    write_csv(table_path, rows)
    plot_rows(rows, figure_path)
    print(f"table={table_path}")
    print(f"figure={figure_path}")


if __name__ == "__main__":
    main()
