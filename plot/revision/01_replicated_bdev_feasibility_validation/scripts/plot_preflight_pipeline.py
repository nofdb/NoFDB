#!/usr/bin/env python3

import argparse
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


CHECK_ORDER = [
    "internal_ip",
    "target_bdf_seen",
    "target_bdf_safe",
    "revision_config_synced",
    "spdk_root_exists",
    "pyelftools_available",
    "no_stale_dpdk_build_tmp",
    "hugepages_configured",
]


def read_rows(path: Path) -> list:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--experiment-id", required=True)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    paper_current = repo_root / "data" / "revision" / args.experiment_id / "paper_current"
    input_path = paper_current / "preflight_pipeline_check.csv"
    rows = read_rows(input_path)
    if not rows:
        raise SystemExit(f"no rows found in {input_path}")

    nodes = sorted({row["node_alias"] for row in rows})
    values = {(row["node_alias"], row["check"]): int(row["value"]) for row in rows}
    matrix = [[values.get((node, check), 0) for check in CHECK_ORDER] for node in nodes]

    fig_width = max(7.5, len(CHECK_ORDER) * 1.25)
    fig_height = max(2.8, len(nodes) * 0.55 + 1.6)
    fig, ax = plt.subplots(figsize=(fig_width, fig_height))
    ax.imshow(matrix, cmap=plt.cm.get_cmap("RdYlGn"), vmin=0, vmax=1, aspect="auto")

    ax.set_xticks(range(len(CHECK_ORDER)))
    ax.set_xticklabels(CHECK_ORDER, rotation=35, ha="right", fontsize=8)
    ax.set_yticks(range(len(nodes)))
    ax.set_yticklabels(nodes, fontsize=9)
    ax.set_title("Revision Bdev Gate Preflight Pipeline Check", fontsize=11)

    for y, node in enumerate(nodes):
        for x, check in enumerate(CHECK_ORDER):
            ok = values.get((node, check), 0)
            ax.text(
                x,
                y,
                "PASS" if ok else "FAIL",
                ha="center",
                va="center",
                fontsize=7,
                color="black",
            )

    ax.set_xlabel("preflight check", fontsize=9)
    ax.set_ylabel("CloudLab node", fontsize=9)
    ax.tick_params(length=0)
    for spine in ax.spines.values():
        spine.set_visible(False)

    fig.tight_layout()

    plot_root = repo_root / "plot" / "revision" / args.experiment_id / "paper_current"
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)

    pdf_path = figure_dir / "preflight_pipeline_check.pdf"
    svg_path = scratch_dir / "preflight_pipeline_check.svg"
    fig.savefig(pdf_path)
    fig.savefig(svg_path)
    plt.close(fig)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")


if __name__ == "__main__":
    main()
