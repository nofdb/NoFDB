#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib as mpl
import matplotlib.pyplot as plt
import numpy as np


EVENT_STYLES = {
    "injected": ("Fault injected", "#b94b4b", (0, (3.0, 1.8))),
    "recover_request": ("Recovery request", "#c47a2c", (0, (2.0, 1.4))),
    "replacement_reuse": ("Prepared instance reused", "#638a57", (0, (1.2, 1.2))),
    "owner_replacement_ready": ("Replacement ready", "#4f8b5a", (0, (2.0, 1.4))),
    "replacement_ready": ("Replacement ready", "#4f8b5a", (0, (2.0, 1.4))),
    "recover_done": ("Client rerouted", "#4b6fae", (0, (2.0, 1.4))),
}


def read_tsv(path: Path):
    with path.open(newline="", encoding="utf-8") as fh:
        yield from csv.DictReader(fh, delimiter="\t")


def first_event_time(events: list[dict[str, str]], name: str) -> float | None:
    for row in events:
        if row["event"] == name:
            return float(row["time_s"])
    return None


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--timeseries", required=True)
    parser.add_argument("--events", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    series = list(read_tsv(Path(args.timeseries)))
    events = list(read_tsv(Path(args.events)))
    x = np.array([float(row["time_s"]) for row in series], dtype=float)
    y = np.array([float(row["throughput_kops"]) for row in series], dtype=float)
    nonzero = y > 0
    if np.any(nonzero):
        x = x[nonzero]
        y = y[nonzero]
    visible = x <= 120.0
    x = x[visible]
    y = y[visible]

    mpl.rcParams.update(
        {
            "font.family": "Times New Roman",
            "font.size": 10.8,
            "axes.labelsize": 10.8,
            "xtick.labelsize": 10.8,
            "ytick.labelsize": 10.8,
            "legend.fontsize": 10.8,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
        }
    )

    fig, ax = plt.subplots(figsize=(3.25, 2.25))
    ax.plot(
        x,
        y,
        color="#2f6fa5",
        linewidth=1.35,
        solid_capstyle="round",
        zorder=4,
    )

    y_max = max(float(np.max(y)) if len(y) else 1.0, 1.0)
    ax.set_ylim(0, y_max * 1.18)
    ax.set_xlim(0, 120.0)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)

    fault_time = first_event_time(events, "injected")
    recover_time = (
        first_event_time(events, "thread_endpoint_refreshed")
        or first_event_time(events, "recover_done")
        or first_event_time(events, "owner_replacement_ready")
    )

    if fault_time is not None:
        fault_window = (x >= fault_time - 1.0) & (x <= fault_time + 3.0)
        if np.any(fault_window):
            local_x = x[fault_window]
            local_y = y[fault_window]
            dip_idx = int(np.argmin(local_y))
            drop_start_idx = max(0, dip_idx - 1)
            drop_start_time = float(local_x[drop_start_idx])
            drop_start_y = float(local_y[drop_start_idx])
        else:
            drop_start_time = fault_time
            drop_start_y = float(np.interp(fault_time, x, y)) if len(x) else y_max * 0.7
        ax.annotate(
            "Fault\nInjection",
            xy=(drop_start_time, drop_start_y),
            xytext=(max(2.0, fault_time - 12.0), y_max * 0.35),
            color="red",
            fontsize=9.4,
            fontweight="bold",
            ha="center",
            va="center",
            arrowprops=dict(arrowstyle="->", color="red", linewidth=0.8),
            zorder=5,
        )

    ax.set_xlabel("Time (s)")
    ax.set_ylabel("Throughput (KOPS)")
    ax.tick_params(axis="x", pad=1.5)
    ax.tick_params(axis="y", pad=1.5)

    if fault_time is not None and recover_time is not None and len(x):
        fault_window = (x >= fault_time - 1.0) & (x <= fault_time + 3.0)
        if np.any(fault_window):
            local_x = x[fault_window]
            local_y = y[fault_window]
            dip_idx = int(np.argmin(local_y))
            dip_time = float(local_x[dip_idx])
            dip_y = float(local_y[dip_idx])
            drop_start_idx = max(0, dip_idx - 1)
            drop_start_time = float(local_x[drop_start_idx])
            drop_start_y = float(local_y[drop_start_idx])
            post = x[x > dip_time]
            post_recovered = x[(x > dip_time) & (y >= drop_start_y * 0.95)]
            recover_visual_time = float(post_recovered[0]) if len(post_recovered) else (
                float(post[0]) if len(post) else recover_time
            )
        else:
            dip_time = fault_time
            drop_start_time = fault_time
            dip_y = float(np.interp(fault_time, x, y)) if len(x) else y_max * 0.7
            drop_start_y = dip_y
            recover_visual_time = recover_time
        left = max(0.0, drop_start_time - 0.45)
        right = recover_visual_time + 0.45
        if right <= left:
            right = left + 0.25
        inset = ax.inset_axes([0.48, 0.18, 0.45, 0.38])
        inset.plot(x, y, color="#2f6fa5", linewidth=1.35, zorder=3)
        inset.set_xlim(left, right)
        local = y[(x >= left) & (x <= right)]
        if len(local):
            low = max(0.0, float(np.min(local)) * 0.94)
            high = float(np.max(local)) * 1.06
        else:
            low = max(0.0, dip_y * 0.85)
            high = dip_y * 1.12
        if high <= low:
            high = low + 1.0
        inset.set_ylim(low, high)
        inset.tick_params(axis="both", labelsize=8.5, pad=1.0, length=2.0)
        inset.set_xlabel("")
        inset.set_ylabel("")
        y_arrow = min(high - (high - low) * 0.08, 350.0)
        if drop_start_y > y_arrow > dip_y and dip_time > drop_start_time:
            frac = (drop_start_y - y_arrow) / (drop_start_y - dip_y)
            recovery_left_time = drop_start_time + frac * (dip_time - drop_start_time)
        else:
            recovery_left_time = drop_start_time
        inset.annotate(
            "",
            xy=(recover_visual_time, y_arrow),
            xytext=(recovery_left_time, y_arrow),
            arrowprops=dict(
                arrowstyle="<->",
                color="red",
                linewidth=0.8,
                shrinkA=0,
                shrinkB=2,
                connectionstyle="arc3,rad=0",
            ),
            zorder=5,
        )
        inset.text(
            (recovery_left_time + recover_visual_time) / 2,
            y_arrow - (high - low) * 0.06,
            "Recovery",
            color="red",
            fontsize=9.4,
            fontweight="bold",
            ha="center",
            va="top",
            zorder=5,
        )
        try:
            ax.indicate_inset_zoom(inset, edgecolor="black", linewidth=0.75)
        except Exception:
            pass


    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(output, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


if __name__ == "__main__":
    main()
