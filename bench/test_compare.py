import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from run import energy_delta, expand, host_state_snapshot, interleaved_rounds, is_dominated, observed_output, pareto_axes, percentile, randomized_order, read_text_optional, run_measured


class GreenFastHarnessTests(unittest.TestCase):
    def test_manifest_java_and_node_adapters_have_sources_and_explicit_compile_kind(self):
        root = Path(__file__).resolve().parents[1]
        manifest_path = root / "bench" / "compare" / "manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["schema_version"], 1)
        self.assertEqual(len(manifest["workloads"]), 2)
        for workload in manifest["workloads"]:
            by_language = {item["language"]: item for item in workload["implementations"]}
            self.assertIn("Java", by_language)
            self.assertIn("JavaScript (Node.js)", by_language)
            for language in ("Java", "JavaScript (Node.js)"):
                implementation = by_language[language]
                self.assertTrue((root / implementation["source"]).is_file())
                self.assertIn(implementation["compile_kind"], {"compile", "syntax_check_only"})
                self.assertTrue(implementation["compile"])
                self.assertTrue(implementation["run"])
                self.assertIn("runtime", implementation)
                expected_kind = "compile" if language == "Java" else "syntax_check_only"
                self.assertEqual(implementation["compile_kind"], expected_kind)

    def test_expands_classes_directory_for_jvm_adapters(self):
        command = expand(["javac", "-d", "{classes}", "{source}"],
                         {"classes": "/tmp/classes", "source": "/tmp/Main.java"})
        self.assertEqual(command, ["javac", "-d", "/tmp/classes", "/tmp/Main.java"])

    def test_interleaved_rounds_are_reproducible_and_balanced(self):
        implementations = [{"language": name} for name in ("Heaven", "C", "Rust", "Zig", "Java", "Node")]
        rounds = interleaved_rounds(implementations, 12, 731)
        self.assertEqual(rounds, interleaved_rounds(implementations, 12, 731))
        self.assertEqual(len(rounds), 12)
        expected = sorted(item["language"] for item in implementations)
        for round_items in rounds:
            self.assertEqual(sorted(item["language"] for item in round_items), expected)
            self.assertEqual(len({item["language"] for item in round_items}), len(expected))
        self.assertGreater(len({tuple(item["language"] for item in round_items) for round_items in rounds}), 1)

    def test_optional_host_metadata_does_not_fail_when_unavailable(self):
        self.assertIsNone(read_text_optional("/definitely/not/a/real/heaven-benchmark-file"))

    def test_host_snapshot_records_load_frequency_and_thermal_context(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            proc = root / "proc"
            sysroot = root / "sys"
            freq = sysroot / "devices/system/cpu/cpu0/cpufreq"
            thermal = sysroot / "class/thermal/thermal_zone0"
            freq.mkdir(parents=True)
            thermal.mkdir(parents=True)
            (proc / "loadavg").parent.mkdir(parents=True, exist_ok=True)
            (proc / "loadavg").write_text("0.42 0.31 0.20 2/100 1234", encoding="utf-8")
            (freq / "scaling_cur_freq").write_text("2400000", encoding="utf-8")
            (freq / "scaling_min_freq").write_text("800000", encoding="utf-8")
            (freq / "scaling_max_freq").write_text("3600000", encoding="utf-8")
            (freq / "scaling_governor").write_text("schedutil", encoding="utf-8")
            (thermal / "type").write_text("x86_pkg_temp", encoding="utf-8")
            (thermal / "temp").write_text("51000", encoding="utf-8")
            snapshot = host_state_snapshot(proc, sysroot)
            self.assertEqual(snapshot["load_average"]["1m"], 0.42)
            self.assertEqual(snapshot["cpu0_frequency"]["current_khz"], 2400000)
            self.assertEqual(snapshot["cpu0_frequency"]["governor"], "schedutil")
            self.assertEqual(snapshot["thermal_zones"][0]["temp_millic"], 51000)
            self.assertEqual(snapshot["thermal_zones"][0]["type"], "x86_pkg_temp")

    def test_host_snapshot_keeps_missing_sensors_null(self):
        with tempfile.TemporaryDirectory() as temporary:
            snapshot = host_state_snapshot(Path(temporary) / "proc",
                                           Path(temporary) / "sys")
            self.assertIsNone(snapshot["load_average"])
            self.assertIsNone(snapshot["cpu0_frequency"])
            self.assertIsNone(snapshot["thermal_zones"])

    def test_randomized_order_is_reproducible_and_does_not_mutate_manifest(self):
        implementations = [{"language": name} for name in ("Heaven", "C", "Rust", "Zig", "Java", "Node")]
        original = list(implementations)
        first = randomized_order(implementations, 1847)
        second = randomized_order(implementations, 1847)
        self.assertEqual(first, second)
        self.assertEqual(implementations, original)
        self.assertEqual(sorted(x["language"] for x in first), sorted(x["language"] for x in original))
        self.assertNotEqual([x["language"] for x in first], [x["language"] for x in original])

    def test_energy_counter_wraparound(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package"}
        self.assertEqual(energy_delta(before, after), 25)

    def test_unavailable_energy_stays_unavailable(self):
        self.assertIsNone(energy_delta(None, {"value_uj": 10}))

    def test_stdout_is_the_only_program_result(self):
        self.assertEqual(observed_output({"stdout": "42\n", "stderr": "warning"}), "42")
        self.assertEqual(observed_output({"stdout": " 42 \n", "stderr": "warning"}), " 42 ")
        self.assertEqual(observed_output({"stdout": "42\n\n", "stderr": "warning"}), "42\n")
        self.assertEqual(observed_output({"stdout": "", "stderr": "42\n"}), "")

    def test_p95_and_p99_use_nearest_rank_with_minimum_sample_counts(self):
        samples = list(range(1, 101))
        self.assertEqual(percentile(samples[:20], 0.95), 19)
        self.assertIsNone(percentile(samples[:19], 0.95))
        self.assertEqual(percentile(samples, 0.99), 99)
        self.assertIsNone(percentile(samples[:99], 0.99))

    def test_percentile_rejects_invalid_fraction(self):
        with self.assertRaises(ValueError):
            percentile([1, 2, 3], 1.0)

    def test_pareto_uses_process_scoped_axes_not_package_energy(self):
        best = {"wall_median_seconds": 1.0, "rss_median_kib": 10, "energy_median_uj": 20, "status": "success"}
        worse = {"wall_median_seconds": 2.0, "rss_median_kib": 20, "energy_median_uj": 30, "status": "success"}
        self.assertEqual(pareto_axes([best, worse]),
                         ["wall_median_seconds", "rss_median_kib"])
        self.assertIs(is_dominated(worse, [best, worse]), True)
        self.assertIs(is_dominated(best, [best, worse]), False)

    def test_pareto_uses_shared_available_axes_without_energy(self):
        best = {"wall_median_seconds": 1.0, "rss_median_kib": 10,
                "energy_median_uj": None, "status": "success"}
        worse = {"wall_median_seconds": 2.0, "rss_median_kib": 20,
                 "energy_median_uj": None, "status": "success"}
        self.assertEqual(pareto_axes([best, worse]),
                         ["wall_median_seconds", "rss_median_kib"])
        self.assertIs(is_dominated(worse, [best, worse]), True)

    def test_missing_axis_does_not_invent_a_pareto_rank(self):
        row = {"wall_median_seconds": 1.0, "rss_median_kib": None, "energy_median_uj": None, "status": "success"}
        self.assertIsNone(is_dominated(row, [row]))

    def test_measures_a_successful_child(self):
        result = run_measured([sys.executable, "-c", "print('42')"], 5)
        self.assertEqual(result["status"], "success")
        self.assertEqual(result["stdout"].strip(), "42")
        self.assertGreater(result["wall_seconds"], 0)

    def test_missing_runtime_stays_unavailable_and_require_all_fails(self):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as temporary:
            temp = Path(temporary)
            source = temp / "fixture.py"
            source.write_text("pass\\n", encoding="utf-8")
            manifest = {
                "schema_version": 1,
                "suite": "missing-runtime-test",
                "workloads": [{
                    "id": "missing-runtime",
                    "unit": "invocation",
                    "description": "availability classification",
                    "expected_stdout": "42\\n",
                    "implementations": [{
                        "language": "MissingRuntime",
                        "source": str(source),
                        "compile": [sys.executable, "-c", "pass"],
                        "run": [str(temp / "not-installed-runtime")],
                        "runtime": str(temp / "not-installed-runtime")
                    }]
                }]
            }
            manifest_path = temp / "manifest.json"
            output = temp / "report.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            proc = subprocess.run(
                [sys.executable, str(root / "bench" / "compare" / "run.py"),
                 "--manifest", str(manifest_path), "--output", str(output),
                 "--runs", "1", "--require-all"],
                cwd=root, capture_output=True, text=True, timeout=15)
            self.assertEqual(proc.returncode, 1, proc.stderr)
            report = json.loads(output.read_text(encoding="utf-8"))
            row = report["workloads"][0]["implementations"][0]
            self.assertEqual(row["status"], "unavailable")
            self.assertTrue(row["runtime_error"])
            self.assertIsNone(row["wall_median_seconds"])
            self.assertIsNone(row["rss_median_kib"])
            self.assertIsNone(row["energy_median_uj"])

    def test_reports_timeout(self):
        result = run_measured([sys.executable, "-c", "import time; time.sleep(2)"], 0.02)
        self.assertEqual(result["status"], "timeout")


if __name__ == "__main__":
    unittest.main()
