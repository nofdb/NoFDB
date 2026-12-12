#!/usr/bin/env python3

from __future__ import annotations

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

EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
REQUIRED_SYNC = "true"
REQUIRED_USE_FSYNC = "false"

BASELINE_COLORS = {"ext4": "#4C78A8", "BlobFS": "#F28E2B"}
VOLUME_COLORS = {
    "Logical KV": "#8CD17D",
    "FS/engine amplification": "#59A14F",
    "Replica fanout extra": "#F28E2B",
}
LATENCY_COLORS = {
    "Replicated bdev service": "#E15759",
    "Filesystem/bridge service": "#76B7B2",
    "Upper residual": "#B07AA1",
}


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def read_key_values(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.exists():
        return values
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if not line or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


def fnum(value: str | None) -> float:
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0


def ratio(numerator: float, denominator: float) -> float:
    if denominator <= 0:
        return 0.0
    return numerator / denominator


def mib(value: float) -> float:
    return value / (1024.0 * 1024.0)


def require_canonical(label: str, manifest: dict[str, str]) -> None:
    sync = manifest.get("rocksdb_sync", "")
    use_fsync = manifest.get("rocksdb_use_fsync", "")
    if sync != REQUIRED_SYNC or use_fsync != REQUIRED_USE_FSYNC:
        raise SystemExit(
            f"{label} iteration is not canonical: "
            f"rocksdb_sync={sync}, rocksdb_use_fsync={use_fsync}; "
            f"required sync={REQUIRED_SYNC}, use_fsync={REQUIRED_USE_FSYNC}"
        )


def row_match(rows: list[dict[str, str]], **conditions: str) -> dict[str, str]:
    for row in rows:
        ok = True
        for key, value in conditions.items():
            if row.get(key) != value:
                ok = False
                break
        if ok:
            return row
    return {}


def sum_field(rows: list[dict[str, str]], field: str, **conditions: object) -> float:
    total = 0.0
    for row in rows:
        ok = True
        for key, value in conditions.items():
            if isinstance(value, set):
                if row.get(key) not in value:
                    ok = False
                    break
            elif row.get(key) != value:
                ok = False
                break
        if ok:
            total += fnum(row.get(field))
    return total


def rocksdb_by_phase(rows: list[dict[str, str]]) -> dict[str, dict[str, str]]:
    return {row.get("phase", ""): row for row in rows}


def ext4_volume_rows(io_rows: list[dict[str, str]]) -> dict[str, dict[str, float | str]]:
    logical_write = sum_field(
        io_rows,
        "bytes",
        layer="rocksdb",
        component="ycsb_logical_workload",
        op="write",
    )
    logical_read = sum_field(
        io_rows,
        "bytes",
        layer="rocksdb",
        component="ycsb_logical_workload",
        op="read",
    )
    parent_write = sum_field(
        io_rows,
        "user_bytes",
        layer="replicated_bdev",
        component="attribution_monitor",
        op={"write", "write_zeroes", "unmap"},
    )
    replica_write = sum_field(
        io_rows,
        "replicated_bytes",
        layer="replicated_bdev",
        component="attribution_monitor",
        op={"write", "write_zeroes", "unmap"},
    )
    parent_read = sum_field(
        io_rows,
        "user_bytes",
        layer="replicated_bdev",
        component="attribution_monitor",
        op="read",
    )
    return {
        "load": {
            "logical_bytes": logical_write,
            "parent_bytes": parent_write,
            "final_bytes": replica_write,
            "note": "ext4 write-side counters use operation-specific rows from the combined YCSB collector window",
        },
        "run": {
            "logical_bytes": logical_read,
            "parent_bytes": parent_read,
            "final_bytes": parent_read,
            "note": "ext4 read-side counters use operation-specific rows from the combined YCSB collector window",
        },
    }


def blobfs_volume_rows(io_rows: list[dict[str, str]]) -> dict[str, dict[str, float | str]]:
    data: dict[str, dict[str, float | str]] = {}
    for phase in ("load", "run"):
        row = row_match(io_rows, phase=phase)
        logical = fnum(row.get("ycsb_logical_bytes"))
        parent = fnum(row.get("parent_total_bytes"))
        final = fnum(row.get("replica_total_bytes"))
        data[phase] = {
            "logical_bytes": logical,
            "parent_bytes": parent,
            "final_bytes": final,
            "note": "BlobFS counters use phase-specific exported monitor windows",
        }
    return data


def volume_segments(logical_bytes: float, parent_bytes: float, final_bytes: float) -> dict[str, float]:
    parent_ratio = ratio(parent_bytes, logical_bytes)
    final_ratio = ratio(final_bytes, logical_bytes)
    return {
        "Logical KV": 1.0 if logical_bytes > 0 else 0.0,
        "FS/engine amplification": max(parent_ratio - 1.0, 0.0),
        "Replica fanout extra": max(final_ratio - max(parent_ratio, 1.0), 0.0),
    }


def ext4_latency_budget(
    latency_rows: list[dict[str, str]], phase: str, op: str, ycsb_ops: float
) -> dict[str, float]:
    ycsb = row_match(latency_rows, layer="rocksdb", component="ycsb_e2e", op=op)
    nbd = row_match(latency_rows, layer="fs_nbd_boundary", component="linux_nbd_stat", op=op)
    parent = row_match(
        latency_rows,
        layer="client_spdk_bdev",
        component="bdev_iostat",
        role="replicated_parent",
        op=op,
    )
    ycsb_avg = fnum(ycsb.get("avg_us"))
    nbd_budget = fnum(nbd.get("avg_us")) * ratio(fnum(nbd.get("io_count")), ycsb_ops)
    parent_budget = fnum(parent.get("avg_us")) * ratio(fnum(parent.get("io_count")), ycsb_ops)
    bridge = max(nbd_budget - parent_budget, 0.0)
    upper = max(ycsb_avg - max(nbd_budget, parent_budget), 0.0)
    return {
        "Replicated bdev service": parent_budget,
        "Filesystem/bridge service": bridge,
        "Upper residual": upper,
    }


def service_time_budget(rows: list[dict[str, str]], ycsb_ops: float, **conditions: object) -> float:
    total = 0.0
    for row in rows:
        ok = True
        for key, value in conditions.items():
            if isinstance(value, set):
                if row.get(key) not in value:
                    ok = False
                    break
            elif row.get(key) != value:
                ok = False
                break
        if ok:
            total += fnum(row.get("avg_us")) * ratio(fnum(row.get("io_count")), ycsb_ops)
    return total


def blobfs_latency_budget(
    latency_rows: list[dict[str, str]], phase: str, dominant_op: str, ycsb_ops: float
) -> dict[str, float]:
    ycsb = row_match(
        latency_rows,
        phase=phase,
        layer="rocksdb",
        component="ycsb_e2e",
        op=dominant_op,
    )
    parent_budget = 0.0
    for op in ("read", "write", "flush", "write_zeroes", "unmap"):
        parent = row_match(
            latency_rows,
            phase=phase,
            layer="replicated_bdev",
            component="parent_latency",
            op=op,
        )
        parent_budget += fnum(parent.get("avg_us")) * ratio(fnum(parent.get("io_count")), ycsb_ops)
    env_budget = service_time_budget(latency_rows, ycsb_ops, phase=phase, layer="blobfs_env")
    fs_budget = max(env_budget - parent_budget, 0.0)
    lower_budget = max(env_budget, parent_budget)
    upper = max(fnum(ycsb.get("avg_us")) - lower_budget, 0.0)
    return {
        "Replicated bdev service": parent_budget,
        "Filesystem/bridge service": fs_budget,
        "Upper residual": upper,
    }


def build_model(repo_root: Path, ext4_iteration_id: str, blobfs_iteration_id: str) -> dict[str, object]:
    data_root = repo_root / "data" / "revision" / EXPERIMENT_ID / "iterations"
    ext4_dir = data_root / ext4_iteration_id
    blobfs_dir = data_root / blobfs_iteration_id

    ext4_manifest = read_key_values(ext4_dir / "run_manifest.meta")
    blobfs_manifest = read_key_values(blobfs_dir / "run_manifest.meta")
    require_canonical("ext4", ext4_manifest)
    require_canonical("BlobFS", blobfs_manifest)

    ext4_rocksdb = rocksdb_by_phase(read_csv(ext4_dir / "metrics" / "rocksdb_summary.csv"))
    blobfs_rocksdb = rocksdb_by_phase(read_csv(blobfs_dir / "metrics" / "rocksdb_summary.csv"))
    ext4_io = read_csv(ext4_dir / "metrics" / "baseline_io_volume_attribution_by_workload.csv")
    ext4_lat = read_csv(ext4_dir / "metrics" / "baseline_latency_attribution_by_workload.csv")
    blobfs_io = read_csv(blobfs_dir / "metrics" / "blobfs_phase_io_summary.csv")
    blobfs_lat = read_csv(blobfs_dir / "metrics" / "baseline_latency_attribution_by_workload.csv")

    performance: dict[str, dict[str, dict[str, float]]] = {"load": {}, "run": {}}
    for phase in ("load", "run"):
        performance[phase]["ext4"] = {
            "avg_us": fnum(ext4_rocksdb[phase].get("avg_us")),
            "throughput_kops": fnum(ext4_rocksdb[phase].get("ops_sec")) / 1000.0,
            "ops": fnum(ext4_rocksdb[phase].get("ops")),
        }
        performance[phase]["BlobFS"] = {
            "avg_us": fnum(blobfs_rocksdb[phase].get("avg_us")),
            "throughput_kops": fnum(blobfs_rocksdb[phase].get("ops_sec")) / 1000.0,
            "ops": fnum(blobfs_rocksdb[phase].get("ops")),
        }

    ext4_volume = ext4_volume_rows(ext4_io)
    blobfs_volume = blobfs_volume_rows(blobfs_io)
    volume: dict[str, dict[str, dict[str, object]]] = {"load": {}, "run": {}}
    for phase in ("load", "run"):
        for baseline, source in (("ext4", ext4_volume[phase]), ("BlobFS", blobfs_volume[phase])):
            logical = float(source["logical_bytes"])
            parent = float(source["parent_bytes"])
            final = float(source["final_bytes"])
            volume[phase][baseline] = {
                "segments": volume_segments(logical, parent, final),
                "logical_bytes": logical,
                "parent_bytes": parent,
                "final_bytes": final,
                "final_ratio": ratio(final, logical),
                "parent_ratio": ratio(parent, logical),
                "note": str(source["note"]),
            }

    latency: dict[str, dict[str, dict[str, float]]] = {"load": {}, "run": {}}
    latency["load"]["ext4"] = ext4_latency_budget(
        ext4_lat, "load", "write", performance["load"]["ext4"]["ops"]
    )
    latency["run"]["ext4"] = ext4_latency_budget(
        ext4_lat, "run", "read", performance["run"]["ext4"]["ops"]
    )
    latency["load"]["BlobFS"] = blobfs_latency_budget(
        blobfs_lat, "load", "write", performance["load"]["BlobFS"]["ops"]
    )
    latency["run"]["BlobFS"] = blobfs_latency_budget(
        blobfs_lat, "run", "read", performance["run"]["BlobFS"]["ops"]
    )

    return {
        "performance": performance,
        "volume": volume,
        "latency": latency,
        "ext4_iteration_id": ext4_iteration_id,
        "blobfs_iteration_id": blobfs_iteration_id,
    }


def annotate_vertical_bars(ax, bars, fmt: str) -> None:
    for bar in bars:
        height = bar.get_height()
        ax.annotate(
            fmt.format(height),
            xy=(bar.get_x() + bar.get_width() / 2.0, height),
            xytext=(0, 3),
            textcoords="offset points",
            ha="center",
            va="bottom",
            fontsize=7,
        )


def plot_performance(ax, model: dict[str, object], metric: str, ylabel: str, label: str) -> None:
    performance = model["performance"]  # type: ignore[index]
    phases = [("load", "Load/write"), ("run", "Run/read")]
    x_positions = [0.0, 1.0]
    width = 0.32
    ext4_values = [performance[phase]["ext4"][metric] for phase, _ in phases]  # type: ignore[index]
    blobfs_values = [performance[phase]["BlobFS"][metric] for phase, _ in phases]  # type: ignore[index]
    bars1 = ax.bar(
        [x - width / 2.0 for x in x_positions],
        ext4_values,
        width=width,
        label="ext4",
        color=BASELINE_COLORS["ext4"],
        edgecolor="black",
        linewidth=0.35,
    )
    bars2 = ax.bar(
        [x + width / 2.0 for x in x_positions],
        blobfs_values,
        width=width,
        label="BlobFS",
        color=BASELINE_COLORS["BlobFS"],
        edgecolor="black",
        linewidth=0.35,
    )
    ymax = max(ext4_values + blobfs_values)
    ax.set_ylim(0, ymax * 1.24)
    ax.set_xticks(x_positions)
    ax.set_xticklabels([phase_label for _, phase_label in phases], fontsize=8)
    ax.set_ylabel(ylabel, fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    annotate_vertical_bars(ax, bars1, "{:.1f}")
    annotate_vertical_bars(ax, bars2, "{:.1f}")
    ax.text(0.5, -0.24, label, transform=ax.transAxes, ha="center", va="top", fontsize=10)


def plot_stacked_hbar(
    ax,
    rows: dict[str, dict[str, float]],
    colors: dict[str, str],
    xlabel: str,
    label: str,
    value_suffix: str,
    legend: bool = False,
) -> None:
    baselines = ["ext4", "BlobFS"]
    y_positions = [1, 0]
    max_total = max(sum(rows[baseline].values()) for baseline in baselines)
    handles = []
    labels = []
    for y, baseline in zip(y_positions, baselines):
        left = 0.0
        for segment, value in rows[baseline].items():
            bar = ax.barh(
                y,
                value,
                left=left,
                height=0.42,
                color=colors[segment],
                edgecolor="black",
                linewidth=0.35,
                label=segment,
            )
            if segment not in labels:
                handles.append(bar[0])
                labels.append(segment)
            if value >= max_total * 0.12:
                ax.text(left + value / 2.0, y, f"{value:.1f}", ha="center", va="center", fontsize=7)
            left += value
        ax.text(left + max_total * 0.015, y, f"{left:.1f}{value_suffix}", ha="left", va="center", fontsize=7)
    ax.set_yticks(y_positions)
    ax.set_yticklabels(baselines, fontsize=8)
    ax.set_xlim(0, max_total * 1.24)
    ax.set_xlabel(xlabel, fontsize=9)
    ax.grid(axis="x", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="x", labelsize=8)
    if legend:
        ax.legend(handles, labels, loc="lower right", fontsize=7, frameon=False)
    ax.text(0.5, -0.29, label, transform=ax.transAxes, ha="center", va="top", fontsize=10)


def volume_plot_rows(model: dict[str, object], phase: str) -> dict[str, dict[str, float]]:
    volume = model["volume"]  # type: ignore[index]
    return {
        baseline: volume[phase][baseline]["segments"]  # type: ignore[index]
        for baseline in ("ext4", "BlobFS")
    }


def latency_plot_rows(model: dict[str, object], phase: str) -> dict[str, dict[str, float]]:
    latency = model["latency"]  # type: ignore[index]
    return {baseline: latency[phase][baseline] for baseline in ("ext4", "BlobFS")}  # type: ignore[index]


def write_summary(path: Path, model: dict[str, object]) -> None:
    fields = [
        "metric_group",
        "phase",
        "baseline",
        "segment",
        "value",
        "unit",
        "formula_or_source",
        "note",
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        performance = model["performance"]  # type: ignore[index]
        for phase in ("load", "run"):
            for baseline in ("ext4", "BlobFS"):
                for metric, unit in (("avg_us", "us"), ("throughput_kops", "KOPS")):
                    writer.writerow(
                        {
                            "metric_group": "performance",
                            "phase": phase,
                            "baseline": baseline,
                            "segment": metric,
                            "value": f"{performance[phase][baseline][metric]:.6f}",  # type: ignore[index]
                            "unit": unit,
                            "formula_or_source": "metrics/rocksdb_summary.csv",
                            "note": "end-to-end YCSB/RocksDB metric",
                        }
                    )
        volume = model["volume"]  # type: ignore[index]
        for phase in ("load", "run"):
            for baseline in ("ext4", "BlobFS"):
                vrow = volume[phase][baseline]  # type: ignore[index]
                for segment, value in vrow["segments"].items():  # type: ignore[union-attr]
                    writer.writerow(
                        {
                            "metric_group": "traffic_amplification",
                            "phase": phase,
                            "baseline": baseline,
                            "segment": segment,
                            "value": f"{value:.6f}",
                            "unit": "x logical KV bytes",
                            "formula_or_source": (
                                "logical=logical_bytes/logical_bytes; "
                                "FS/engine=max(parent_bytes/logical_bytes-1,0); "
                                "fanout=max(final_bytes/logical_bytes-parent_bytes/logical_bytes,0)"
                            ),
                            "note": vrow["note"],
                        }
                    )
        latency = model["latency"]  # type: ignore[index]
        for phase in ("load", "run"):
            for baseline in ("ext4", "BlobFS"):
                for segment, value in latency[phase][baseline].items():  # type: ignore[index]
                    writer.writerow(
                        {
                            "metric_group": "service_time_budget",
                            "phase": phase,
                            "baseline": baseline,
                            "segment": segment,
                            "value": f"{value:.6f}",
                            "unit": "us per user operation",
                            "formula_or_source": (
                                "segment_io_avg_us * segment_io_count / user_operation_count; "
                                "residual is bounded at zero"
                            ),
                            "note": "service-time budget, not a strict serial critical path trace",
                        }
                    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--ext4-iteration-id", required=True)
    parser.add_argument("--blobfs-iteration-id", required=True)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    model = build_model(repo_root, args.ext4_iteration_id, args.blobfs_iteration_id)

    plot_root = (
        repo_root
        / "plot"
        / "revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.blobfs_iteration_id
    )
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(3, 2, figsize=(7.25, 7.9))
    plot_performance(axes[0][0], model, "avg_us", "Average latency (us)", "(a) End-to-end latency")
    plot_performance(axes[0][1], model, "throughput_kops", "Throughput (KOPS)", "(b) End-to-end throughput")
    axes[0][0].legend(loc="upper right", fontsize=7, frameon=False)

    plot_stacked_hbar(
        axes[1][0],
        volume_plot_rows(model, "load"),
        VOLUME_COLORS,
        "Traffic amplification over logical KV bytes",
        "(c) Load/write traffic amplification",
        "x",
        legend=True,
    )
    plot_stacked_hbar(
        axes[1][1],
        volume_plot_rows(model, "run"),
        VOLUME_COLORS,
        "Traffic amplification over logical KV bytes",
        "(d) Run/read traffic amplification",
        "x",
    )
    plot_stacked_hbar(
        axes[2][0],
        latency_plot_rows(model, "load"),
        LATENCY_COLORS,
        "Service time per user operation (us)",
        "(e) Load/write service-time budget",
        " us",
        legend=True,
    )
    plot_stacked_hbar(
        axes[2][1],
        latency_plot_rows(model, "run"),
        LATENCY_COLORS,
        "Service time per user operation (us)",
        "(f) Run/read service-time budget",
        " us",
    )

    for ax in axes.flat:
        for spine in ax.spines.values():
            spine.set_linewidth(0.8)

    fig.subplots_adjust(left=0.095, right=0.992, top=0.982, bottom=0.075, hspace=0.72, wspace=0.28)

    pdf_path = figure_dir / "ext4_blobfs_combined_breakdown.pdf"
    svg_path = scratch_dir / "ext4_blobfs_combined_breakdown.svg"
    table_path = table_dir / "ext4_blobfs_combined_breakdown_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary(table_path, model)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {table_path}")


if __name__ == "__main__":
    main()
