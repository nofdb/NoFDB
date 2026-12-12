#!/usr/bin/env python3

from __future__ import annotations

import csv
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from eval10_matrix import points, validate
from normalize_random_single_hot import normalize
from promote_random_single_hot import merge_measured_tables, validate_measured_table
from promote_single_hot_read_retest import replace_rows


def write_point(
    root: Path,
    point: dict[str, object],
    bad_distribution: bool = False,
    bad_cache_clear: bool = False,
) -> None:
    point_id = str(point["point_id"])
    profile = str(point["profile"])
    threads = int(point["client_threads"])
    base = (
        f"rdma_load_run_rf3_{threads}ct_3owners_1000000rec_1000000ops_"
        f"point-{point_id}.run_{profile}"
    )
    workload = str(point["workload"])
    cache_mode = str(point["cache_mode"])
    single_hot = point["distribution"] == "single_hot"
    request_distribution = "constant" if single_hot else "uniform"
    if bad_distribution:
        request_distribution = "uniform"
    read_prop = "1" if workload == "read" else "0"
    update_prop = "1" if workload == "write" else "0"

    export = root / f"{base}.export.log"
    export.write_text(
        "# Run duration (sec): 10\n"
        "# Run operations:\t1000000\n"
        "# Run throughput (KOPS): 100\n"
        "Count: 1000000 Average: 10 Min: 1 Max: 20\n"
        "Percentiles(us): P50: 8 P90: 15 P95: 18 P99: 20 P99.9: 20 P99.99: 20\n",
        encoding="utf-8",
    )
    marker = (
        "# Pre-run constant-key update: logical_key=0 "
        "key=user12161962213042174405 status=ok\n"
        if profile == "single_hot_read"
        else ""
    )
    (root / f"{base}.log").write_text(
        marker + "YCSB point completed\n", encoding="utf-8"
    )
    (root / f"{base}.spec").write_text(
        "recordcount=1000000\n"
        "operationcount=1000000\n"
        f"readproportion={read_prop}\n"
        f"updateproportion={update_prop}\n"
        "scanproportion=0\n"
        "insertproportion=0\n"
        "readmodifywriteproportion=0\n"
        f"requestdistribution={request_distribution}\n"
        "requestkey=0\n"
        f"pre_run_update_constant_key={'true' if profile == 'single_hot_read' else 'false'}\n"
        f"eval_point_id={point_id}\n"
        f"eval_client_threads={threads}\n"
        "eval_replication_factor=3\n"
        f"eval_read_cache_enabled={'1' if cache_mode == 'cache_on' else '0'}\n"
        "nofdb_full_transport=rdma\n"
        "nofdb_wal_buffered_nvmeof_mode=0\n"
        f"nofdb_full_special_before_run={'CLEAR_READ_CACHE' if bad_cache_clear else ''}\n",
        encoding="utf-8",
    )


class MatrixTest(unittest.TestCase):
    def test_matrix_is_complete_and_pair_order_is_counterbalanced(self) -> None:
        for cache_mode in ("cache_off", "cache_on"):
            rows = points(cache_mode)
            validate(rows)
            self.assertEqual(20, len(rows))
            for index in range(0, len(rows), 2):
                first, second = rows[index : index + 2]
                self.assertEqual(first["pair_id"], second["pair_id"])
                workload_index = 0 if first["workload"] == "read" else 1
                thread_index = (1, 2, 4, 8, 16).index(int(first["client_threads"]))
                expected_first = (
                    "uniform_random"
                    if (workload_index + thread_index) % 2 == 0
                    else "single_hot"
                )
                self.assertEqual(expected_first, first["distribution"])

        all_rows = points("all")
        validate(all_rows)
        self.assertEqual(40, len(all_rows))
        self.assertEqual(40, len({row["point_id"] for row in all_rows}))

    def test_tsv_has_twenty_unique_conditions(self) -> None:
        buffer = io.StringIO()
        rows = points()
        writer = csv.DictWriter(buffer, fieldnames=list(rows[0]), delimiter="\t")
        writer.writeheader()
        writer.writerows(rows)
        parsed = list(csv.DictReader(io.StringIO(buffer.getvalue()), delimiter="\t"))
        self.assertEqual(20, len(parsed))
        self.assertEqual(20, len({row["point_id"] for row in parsed}))


class NormalizerTest(unittest.TestCase):
    def test_complete_fixture_normalizes(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            raw = root / "raw"
            out = root / "normalized"
            raw.mkdir()
            for point in points():
                write_point(raw, point)
            rows = normalize(raw, out, "fixture", Path(__file__).resolve().parents[4])
            self.assertEqual(20, len(rows))
            overall = (out / "random_single_hot_overall_metrics.tsv").read_text(
                encoding="utf-8"
            )
            self.assertTrue(overall.startswith("# data_class=measured\n"))
            self.assertTrue((out / "run_metadata.tsv").is_file())
            validate_measured_table(out / "random_single_hot_overall_metrics.tsv")

    def test_cache_modes_normalize_and_promote_together(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            inputs = []
            for cache_mode in ("cache_on", "cache_off"):
                raw = root / f"raw_{cache_mode}"
                out = root / f"normalized_{cache_mode}"
                raw.mkdir()
                for point in points(cache_mode):
                    write_point(raw, point)
                normalize(
                    raw,
                    out,
                    f"fixture_{cache_mode}",
                    Path(__file__).resolve().parents[4],
                    cache_mode=cache_mode,
                )
                inputs.append(out / "random_single_hot_overall_metrics.tsv")

            metadata, rows, _fieldnames = merge_measured_tables(inputs)
            self.assertEqual("cache_off,cache_on", metadata["cache_modes"])
            self.assertEqual(40, len(rows))
            repo_root = Path(__file__).resolve().parents[4]
            promoted = root / "data" / "paper_current" / "metrics.tsv"
            pdf = root / "figures" / "paper_current" / "figure.pdf"
            subprocess.run(
                [
                    sys.executable,
                    str(Path(__file__).with_name("promote_random_single_hot.py")),
                    "--input",
                    str(inputs[0]),
                    "--input",
                    str(inputs[1]),
                    "--data-output",
                    str(promoted),
                    "--pdf-output",
                    str(pdf),
                    "--plot-script",
                    str(
                        repo_root
                        / "plot/evaluation/10_hotspot_read_balance/scripts/plot_random_single_hot_performance.py"
                    ),
                ],
                check=True,
                stdout=subprocess.DEVNULL,
            )
            self.assertTrue(promoted.is_file())
            self.assertGreater(pdf.stat().st_size, 0)

            replacements = []
            for cache_mode in ("cache_on", "cache_off"):
                selected = {
                    str(point["point_id"])
                    for point in points(cache_mode)
                    if point["workload"] == "read"
                    and point["distribution"] == "single_hot"
                }
                raw = root / f"replacement_raw_{cache_mode}"
                out = root / f"replacement_normalized_{cache_mode}"
                raw.mkdir()
                for point in points(cache_mode):
                    if str(point["point_id"]) in selected:
                        write_point(raw, point)
                normalize(
                    raw,
                    out,
                    f"replacement_{cache_mode}",
                    repo_root,
                    cache_mode=cache_mode,
                    point_ids=selected,
                )
                replacements.append(out / "random_single_hot_overall_metrics.tsv")

            replacement_metadata, replacement_rows, _replacement_fields = replace_rows(
                promoted, replacements
            )
            self.assertEqual(40, len(replacement_rows))
            self.assertIn(
                "replacement_cache_on", replacement_metadata["source_run_ids"]
            )
            self.assertEqual(
                10,
                sum(
                    row["method_version"] == "post_load_update_v2"
                    and row["workload"] == "read"
                    and row["distribution"] == "single_hot"
                    for row in replacement_rows
                ),
            )

    def test_missing_point_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            raw = root / "raw"
            raw.mkdir()
            for point in points()[1:]:
                write_point(raw, point)
            with self.assertRaisesRegex(ValueError, "missing formal points"):
                normalize(raw, root / "normalized", "fixture", root)

    def test_single_hot_uniform_spec_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            raw = root / "raw"
            raw.mkdir()
            for point in points():
                write_point(
                    raw,
                    point,
                    bad_distribution=point["point_id"] == "read_singlehot_t01",
                )
            with self.assertRaisesRegex(ValueError, "requestdistribution"):
                normalize(raw, root / "normalized", "fixture", root)

    def test_cache_clear_before_run_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            raw = root / "raw"
            raw.mkdir()
            for point in points():
                write_point(
                    raw,
                    point,
                    bad_cache_clear=point["point_id"] == "read_singlehot_t01",
                )
            with self.assertRaisesRegex(ValueError, "nofdb_full_special_before_run"):
                normalize(raw, root / "normalized", "fixture", root)

    def test_extra_point_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            raw = root / "raw"
            raw.mkdir()
            for point in points():
                write_point(raw, point)
            extra = dict(points()[0])
            extra["point_id"] = "unexpected_point"
            write_point(raw, extra)
            with self.assertRaisesRegex(ValueError, "unexpected formal point"):
                normalize(raw, root / "normalized", "fixture", root)

    def test_placeholder_promotion_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            table = Path(temp) / "placeholder.tsv"
            table.write_text(
                "# data_class=placeholder\n"
                "# measurement_count_per_condition=1\n"
                "workload\tdistribution\tclient_threads\tthroughput_kops\n",
                encoding="utf-8",
            )
            with self.assertRaisesRegex(ValueError, "non-measured"):
                validate_measured_table(table)


if __name__ == "__main__":
    unittest.main()
