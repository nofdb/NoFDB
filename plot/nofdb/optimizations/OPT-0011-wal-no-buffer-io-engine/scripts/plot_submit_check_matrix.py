#!/usr/bin/env python3

import argparse
import csv
import math
import re
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


SERIES_ORDER = [
    (4096, 1),
    (4096, 2),
    (8192, 1),
    (8192, 2),
]

IO_STYLES = {
    4096: {"label": "4 KiB", "color": "#0B63A5", "marker": "D"},
    8192: {"label": "8 KiB", "color": "#B3342B", "marker": "p"},
}

WORKER_STYLES = {
    1: {"label": "1 worker", "linestyle": "-", "overlay_marker": None},
    2: {"label": "2 workers", "linestyle": (0, (3.8, 2.0)), "overlay_marker": "o"},
}

PERCENTILE_MAP = {
    "50.00000": "p50",
    "90.00000": "p90",
    "95.00000": "p95",
    "99.00000": "p99",
    "99.50000": "p995",
    "99.90000": "p999",
    "99.99000": "p9999",
    "99.99900": "p99999",
    "99.99990": "p999999",
    "99.99999": "p9999999",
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


def as_int(value: str) -> int:
    return int(float(value))


def read_status(path: Path) -> list[dict]:
    with path.open(newline="") as fh:
        rows = list(csv.DictReader(fh))
    for row in rows:
        row["io_size"] = as_int(row["io_size"])
        row["qd"] = as_int(row["qd"])
        row["workers"] = as_int(row["workers"])
        row["seconds"] = as_int(row["seconds"])
    return rows


def parse_log(path: Path) -> dict:
    total = {}
    core_percentiles: dict[str, dict[str, float]] = {}
    current_core = None

    total_re = re.compile(
        r"^Total\s*:\s*"
        r"(?P<iops>[0-9.]+)\s+"
        r"(?P<mib_s>[0-9.]+)\s+"
        r"(?P<avg_us>[0-9.]+)\s+"
        r"(?P<min_us>[0-9.]+)\s+"
        r"(?P<max_us>[0-9.]+)"
    )
    core_re = re.compile(r"Summary latency data for.*core\s+(?P<core>[0-9]+):")
    pct_re = re.compile(r"^\s*(?P<pct>[0-9.]+)%\s*:\s*(?P<lat>[0-9.]+)us")

    for line in path.read_text(errors="replace").splitlines():
        match = total_re.match(line)
        if match:
            total = {key: float(value) for key, value in match.groupdict().items()}
            continue

        match = core_re.search(line)
        if match:
            current_core = match.group("core")
            core_percentiles.setdefault(current_core, {})
            continue

        if current_core:
            match = pct_re.match(line)
            if match:
                key = PERCENTILE_MAP.get(match.group("pct"))
                if key:
                    core_percentiles[current_core][key] = float(match.group("lat"))

    if not total:
        raise ValueError(f"missing Total line in {path}")

    result = dict(total)
    result["worker_cores"] = ";".join(sorted(core_percentiles, key=int))
    result["histogram_scope"] = "max_per_worker"

    for key in ["p50", "p90", "p95", "p99", "p995", "p999", "p9999", "p99999", "p999999", "p9999999"]:
        values = [pcts[key] for pcts in core_percentiles.values() if key in pcts]
        result[f"{key}_max_worker_us"] = max(values) if values else math.nan
        result[f"{key}_avg_worker_us"] = sum(values) / len(values) if values else math.nan

    return result


def write_csv(path: Path, rows: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "case_id",
        "status",
        "io_size",
        "queue_depth",
        "workers",
        "core_mask",
        "worker_cores",
        "seconds",
        "iops",
        "kops",
        "mib_s",
        "avg_us",
        "min_us",
        "max_us",
        "p50_max_worker_us",
        "p90_max_worker_us",
        "p95_max_worker_us",
        "p99_max_worker_us",
        "p999_max_worker_us",
        "p9999_max_worker_us",
        "p99999_max_worker_us",
        "histogram_scope",
        "log_path",
    ]
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields)
        writer.writeheader()
        for row in rows:
            writer.writerow({field: row.get(field, "") for field in fields})


def summarize_run(run_dir: Path) -> list[dict]:
    rows = []
    for status in read_status(run_dir / "status.csv"):
        local_log = run_dir / "logs" / Path(status["log_file"]).name
        metrics = parse_log(local_log)
        row = {
            "case_id": status["case_id"],
            "status": status["status"],
            "io_size": status["io_size"],
            "queue_depth": status["qd"],
            "workers": status["workers"],
            "core_mask": status["core_mask"],
            "seconds": status["seconds"],
            "log_path": str(local_log),
            **metrics,
        }
        row["kops"] = row["iops"] / 1000.0
        rows.append(row)
    rows.sort(key=lambda r: (r["io_size"], r["workers"], r["queue_depth"]))
    return rows


def read_metrics_csv(path: Path) -> list[dict]:
    rows = []
    int_fields = {"io_size", "queue_depth", "workers", "seconds"}
    float_fields = {
        "iops",
        "kops",
        "mib_s",
        "avg_us",
        "min_us",
        "max_us",
        "p50_max_worker_us",
        "p90_max_worker_us",
        "p95_max_worker_us",
        "p99_max_worker_us",
        "p999_max_worker_us",
        "p9999_max_worker_us",
        "p99999_max_worker_us",
    }
    with path.open(newline="") as fh:
        for row in csv.DictReader(fh):
            converted = {}
            for key, value in row.items():
                if key in int_fields:
                    converted[key] = as_int(value)
                elif key in float_fields:
                    converted[key] = float(value) if value else math.nan
                else:
                    converted[key] = value
            rows.append(converted)
    rows.sort(key=lambda r: (r["io_size"], r["workers"], r["queue_depth"]))
    return rows


def style_axis(ax):
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.set_box_aspect(PANEL_BOX_ASPECT)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="both", which="major", pad=1.6)


def series_label(io_size: int, workers: int) -> str:
    return f"{IO_STYLES[io_size]['label']}, {WORKER_STYLES[workers]['label']}"


def plot_style(io_size: int, workers: int) -> dict:
    io_style = IO_STYLES[io_size]
    worker_style = WORKER_STYLES[workers]
    color = io_style["color"]
    return {
        "color": color,
        "marker": io_style["marker"],
        "linestyle": worker_style["linestyle"],
        "linewidth": 1.5,
        "markersize": 5.4,
        "markeredgewidth": 1.15,
        "markeredgecolor": color,
        "markerfacecolor": "white",
        "fillstyle": "full",
        "label": series_label(io_size, workers),
    }


def overlay_style(io_size: int, workers: int):
    marker = WORKER_STYLES[workers]["overlay_marker"]
    if marker is None:
        return None
    color = IO_STYLES[io_size]["color"]
    return {
        "color": color,
        "marker": marker,
        "linestyle": "None",
        "markersize": 1.8,
        "markeredgewidth": 0.85,
        "markerfacecolor": color,
        "label": "_nolegend_",
    }


def legend_handle(io_size: int, workers: int):
    style = plot_style(io_size, workers)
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
    overlay = overlay_style(io_size, workers)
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


def points_for(rows: list[dict], io_size: int, workers: int) -> list[dict]:
    points = [
        row
        for row in rows
        if row["status"] == "ok" and row["io_size"] == io_size and row["workers"] == workers
    ]
    points.sort(key=lambda row: row["queue_depth"])
    return points


def plot_series(ax, rows: list[dict], io_size: int, workers: int, y_key: str):
    points = points_for(rows, io_size, workers)
    qds = [row["queue_depth"] for row in points]
    x = list(range(len(qds)))
    y = [row[y_key] for row in points]
    style = plot_style(io_size, workers)
    style["zorder"] = 3 if workers == 1 else 4
    ax.plot(x, y, **style)
    overlay = overlay_style(io_size, workers)
    if overlay:
        overlay["zorder"] = style["zorder"]
        ax.plot(x, y, **overlay)
    return qds


def plot_matrix(rows: list[dict], output: Path):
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
    ax_thr = fig.add_axes([
        ax_left / fig_w,
        ax_bottom / fig_h,
        ax_w / fig_w,
        ax_h / fig_h,
    ])
    ax_p99 = fig.add_axes([
        (ax_left + ax_w + ax_gap) / fig_w,
        ax_bottom / fig_h,
        ax_w / fig_w,
        ax_h / fig_h,
    ])

    qd_labels = []
    for io_size, workers in SERIES_ORDER:
        qd_labels = plot_series(ax_thr, rows, io_size, workers, "kops") or qd_labels
        qd_labels = plot_series(ax_p99, rows, io_size, workers, "p99_max_worker_us") or qd_labels

    for ax in [ax_thr, ax_p99]:
        style_axis(ax)
        ax.set_xlabel("Queue Depth per Worker", labelpad=1.0)
        ax.set_xticks(range(len(qd_labels)))
        ax.set_xticklabels([str(qd) for qd in qd_labels])

    max_kops = max((row["kops"] for row in rows if row["status"] == "ok"), default=1)
    max_p99 = max((row["p99_max_worker_us"] for row in rows if row["status"] == "ok"), default=1)

    ax_thr.set_ylabel("Throughput (KOPS)", labelpad=1.0)
    ax_thr.set_ylim(0, max_kops * 1.12)
    ax_thr.yaxis.set_major_locator(MaxNLocator(nbins=5))

    ax_p99.set_ylabel("Max Worker P99 (us)", labelpad=1.0)
    ax_p99.set_ylim(0, max_p99 * 1.15)
    ax_p99.yaxis.set_major_locator(MaxNLocator(nbins=5))

    handles = [legend_handle(io_size, workers) for io_size, workers in SERIES_ORDER]
    labels = [series_label(io_size, workers) for io_size, workers in SERIES_ORDER]
    fig.legend(
        handles,
        labels,
        loc="lower center",
        bbox_to_anchor=(0.5, legend_bottom / fig_h),
        ncol=2,
        frameon=False,
        columnspacing=0.86,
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
        "(a) NoF submit/check replicated write matrix",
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
    parser.add_argument("--run-id", default="20260612_submit_check_matrix_r01")
    parser.add_argument("--output-id", default=None)
    parser.add_argument("--metrics-csv", default=None)
    parser.add_argument("--summarize-only", action="store_true")
    args = parser.parse_args()

    repo = Path(args.repo_root)
    opt = "OPT-0011-wal-no-buffer-io-engine"
    output_id = args.output_id or args.run_id
    table_dir = repo / "plot" / "nofdb" / "optimizations" / opt / "tables" / output_id
    figure_dir = repo / "plot" / "nofdb" / "optimizations" / opt / "figures" / output_id

    if args.metrics_csv:
        metrics_path = Path(args.metrics_csv)
        rows = read_metrics_csv(metrics_path)
        write_csv(table_dir / "submit_check_matrix.csv", rows)
    else:
        run_dir = repo / "data" / "nofdb" / "optimizations" / opt / "runs" / args.run_id
        rows = summarize_run(run_dir)
        metrics_path = table_dir / "submit_check_matrix.csv"
        write_csv(metrics_path, rows)

    if not args.summarize_only:
        plot_matrix(rows, figure_dir / "submit_check_matrix.pdf")

    print(f"rows={len(rows)}")
    print(f"metrics={metrics_path}")
    if not args.summarize_only:
        print(f"figure={figure_dir / 'submit_check_matrix.pdf'}")


if __name__ == "__main__":
    main()
