#!/usr/bin/env python3

import argparse
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


plt.rcParams.update(
    {
        "font.family": "Times New Roman",
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "axes.unicode_minus": False,
    }
)

METHOD_ORDER = ["NVMe Direct", "NVMe-oF", "Replicated Bdev"]
WORKLOADS = [("randread", "(a) Read"), ("randwrite", "(b) Write")]
COLORS = {
    "NVMe Direct": "#4C78A8",
    "NVMe-oF": "#59A14F",
    "Replicated Bdev": "#E15759",
}


def read_rows(path: Path) -> list[dict]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--experiment-id", default="01_replicated_bdev_feasibility_validation")
    parser.add_argument("--input-name", default="bdev_method_iops_comparison.csv")
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    paper_current = repo_root / "data" / "revision" / args.experiment_id / "paper_current"
    input_path = paper_current / args.input_name
    rows = read_rows(input_path)
    if not rows:
        raise SystemExit(f"no rows found in {input_path}")

    jobs = sorted({int(row["jobs"]) for row in rows})
    values = {
        (row["method"], row["workload"], int(row["jobs"])): float(row["iops"]) / 1000.0
        for row in rows
    }

    fig, axes = plt.subplots(1, 2, figsize=(6.55, 2.35), sharey=True)
    width = 0.22
    x_positions = list(range(len(jobs)))
    offsets = {
        method: (idx - (len(METHOD_ORDER) - 1) / 2) * width
        for idx, method in enumerate(METHOD_ORDER)
    }

    for ax, (workload, title) in zip(axes, WORKLOADS):
        for method in METHOD_ORDER:
            y_values = [values[(method, workload, job)] for job in jobs]
            ax.bar(
                [x + offsets[method] for x in x_positions],
                y_values,
                width=width,
                label=method,
                color=COLORS[method],
                edgecolor="black",
                linewidth=0.35,
            )
        ax.set_xticks(x_positions)
        ax.set_xticklabels([str(job) for job in jobs], fontsize=9)
        ax.set_xlabel("fio jobs", fontsize=9)
        ax.grid(axis="y", color="#D6D6D6", linewidth=0.6)
        ax.set_axisbelow(True)
        ax.tick_params(axis="y", labelsize=9)
        ax.text(
            0.5,
            -0.31,
            title,
            transform=ax.transAxes,
            ha="center",
            va="top",
            fontsize=10,
        )

    axes[0].set_ylabel("IOPS (K)", fontsize=9)
    handles, labels = axes[0].get_legend_handles_labels()
    fig.legend(
        handles,
        labels,
        loc="upper center",
        bbox_to_anchor=(0.5, 1.01),
        ncol=3,
        fontsize=8,
        frameon=False,
        handlelength=1.8,
        columnspacing=1.2,
    )
    fig.subplots_adjust(left=0.085, right=0.995, top=0.82, bottom=0.28, wspace=0.16)

    plot_root = repo_root / "plot" / "revision" / args.experiment_id / "paper_current"
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    pdf_path = figure_dir / "bdev_method_iops_comparison.pdf"
    svg_path = scratch_dir / "bdev_method_iops_comparison.svg"
    table_path = table_dir / "bdev_method_iops_comparison.csv"

    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)

    with table_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {table_path}")


if __name__ == "__main__":
    main()
