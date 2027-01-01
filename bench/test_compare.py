import json
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from run import (allocation_diagnostic_command, bootstrap_median_ci, command_output, counterbalanced_round_order, energy_delta, expand,
                 implementation_metadata, is_dominated, median_absolute_deviation, observed_output,
                 pareto_axes, command_version, parse_version_output, percentile, run_measured,
                 dirty_from_status, git_status_snapshot, UNAVAILABLE_METRIC_REASONS, parse_allocation_stats)


class GreenFastHarnessTests(unittest.TestCase):

    def test_dirty_status_preserves_unknown_and_detects_changes(self):
        self.assertIsNone(dirty_from_status(None))
        self.assertFalse(dirty_from_status([]))
        self.assertTrue(dirty_from_status(["1 .M N... 100644 100644 100644 abc def file.py"]))

    def test_git_status_snapshot_is_a_list_when_git_is_available(self):
        status = git_status_snapshot()
        self.assertTrue(status is None or isinstance(status, list))

    def test_git_status_snapshot_detects_tracked_and_untracked_changes_but_not_ignored_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            subprocess.run(["git", "-C", str(root), "config", "user.email", "bench-test@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(root), "config", "user.name", "Benchmark Test"], check=True)
            tracked = root / "tracked.txt"
            tracked.write_text("baseline\n", encoding="utf-8")
            (root / ".gitignore").write_text("build/\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(root), "add", "tracked.txt", ".gitignore"], check=True)
            subprocess.run(["git", "-C", str(root), "commit", "-qm", "baseline"], check=True)
            self.assertEqual(git_status_snapshot(root), [])

            tracked.write_text("modified\n", encoding="utf-8")
            self.assertTrue(dirty_from_status(git_status_snapshot(root)))
            subprocess.run(["git", "-C", str(root), "checkout", "--", "tracked.txt"], check=True)

            (root / "new-source.hvn").write_text("x\n", encoding="utf-8")
            self.assertTrue(dirty_from_status(git_status_snapshot(root)))
            (root / "new-source.hvn").unlink()

            (root / "build").mkdir()
            (root / "build" / "generated.bin").write_bytes(b"ignored")
            self.assertEqual(git_status_snapshot(root), [])

    def test_median_absolute_deviation_is_robust_to_outlier(self):
        self.assertEqual(median_absolute_deviation([1, 2, 2, 3, 100]), 1)

    def test_bootstrap_median_ci_is_deterministic_and_contains_median(self):
        values = [10, 11, 12, 12, 13, 14, 100]
        first = bootstrap_median_ci(values, iterations=1000, seed=17)
        second = bootstrap_median_ci(values, iterations=1000, seed=17)
        self.assertEqual(first, second)
        self.assertLessEqual(first["lower"], 12)
        self.assertGreaterEqual(first["upper"], 12)
        self.assertEqual(first["method"], "percentile_bootstrap_median")

    def test_bootstrap_requires_enough_resamples(self):
        with self.assertRaises(ValueError):
            bootstrap_median_ci([1, 2, 3], iterations=99)

    def test_energy_counter_wraparound(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package"}
        self.assertEqual(energy_delta(before, after), 25)

    def test_unavailable_energy_stays_unavailable(self):
        self.assertIsNone(energy_delta(None, {"value_uj": 10}))

    def test_energy_counter_rejects_domain_change(self):
        before = {"value_uj": 100, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 150, "max_uj": 1000, "domain": "package-1"}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_counter_requires_identified_domain(self):
        before = {"value_uj": 100, "max_uj": 1000, "domain": None}
        after = {"value_uj": 150, "max_uj": 1000, "domain": None}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_counter_rejects_changed_or_missing_wrap_range(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package-0"}
        changed = {"value_uj": 15, "max_uj": 2000, "domain": "package-0"}
        missing = {"value_uj": 15, "max_uj": None, "domain": "package-0"}
        self.assertIsNone(energy_delta(before, changed))
        self.assertIsNone(energy_delta(before, missing))

    def test_energy_counter_rejects_out_of_range_values(self):
        before = {"value_uj": 1001, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 10, "max_uj": 1000, "domain": "package-0"}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_counter_rejects_increasing_values_outside_range(self):
        before = {"value_uj": 1001, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 1002, "max_uj": 1000, "domain": "package-0"}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_counter_rejects_invalid_range_metadata(self):
        for maximum in (0, -1, "1000", True):
            before = {"value_uj": 10, "max_uj": maximum, "domain": "package-0"}
            after = {"value_uj": 20, "max_uj": maximum, "domain": "package-0"}
            self.assertIsNone(energy_delta(before, after))

    def test_stdout_is_the_only_program_result(self):
        self.assertEqual(observed_output({"stdout": "42\n", "stderr": "warning"}), "42")
        self.assertEqual(observed_output({"stdout": " 42 \n", "stderr": "warning"}), " 42 ")
        self.assertEqual(observed_output({"stdout": "42\n\n", "stderr": "warning"}), "42\n")
        self.assertEqual(observed_output({"stdout": "", "stderr": "42\n"}), "")

    def test_counterbalanced_round_order_balances_every_position(self):
        base = ["A", "B", "C", "D"]
        rounds = [counterbalanced_round_order(base, i) for i in range(8)]
        for position in range(len(base)):
            self.assertEqual({order[position] for order in rounds[:4]}, set(base))
            self.assertEqual({order[position] for order in rounds[4:]}, set(base))
        self.assertEqual(rounds[0], base)
        self.assertEqual(rounds[1], ["B", "C", "D", "A"])
        self.assertEqual(rounds[4], list(reversed(base)))

    def test_counterbalanced_order_rejects_negative_round(self):
        with self.assertRaises(ValueError):
            counterbalanced_round_order(["A"], -1)

    def test_command_version_accepts_explicit_version_argv(self):
        self.assertEqual(command_version([sys.executable, "--version"]).split()[0], "Python")

    def test_version_parser_rejects_successful_unknown_option_diagnostic(self):
        self.assertIsNone(parse_version_output("Unknown option: --version\n", "", 0))
        self.assertIsNone(parse_version_output("usage: tool\n", "", 0))
        self.assertIsNone(parse_version_output("tool 1.2\n", "", 2))
        self.assertEqual(parse_version_output("tool 1.2\n", "", 0), "tool 1.2")


    def test_java_and_node_adapters_are_declared_with_explicit_runtime_profiles(self):
        root = Path(__file__).resolve().parents[1]
        manifest = json.loads((root / "bench" / "compare" / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(len(manifest["workloads"]), 3)
        for workload in manifest["workloads"][:2]:
            self.assertTrue(workload.get("profile"))
            self.assertTrue(workload.get("comparison_class"))
            self.assertTrue(workload.get("comparability_notes"))
            by_language = {item["language"]: item for item in workload["implementations"]}
            self.assertIn("Java", by_language)
            self.assertIn("JavaScript (Node.js)", by_language)
            for language in ("Java", "JavaScript (Node.js)"):
                implementation = by_language[language]
                self.assertTrue((root / implementation["source"]).is_file())
                self.assertTrue(implementation["compile"])
                self.assertTrue(implementation["run"])
                self.assertTrue(implementation.get("runtime_engine"))
                self.assertEqual(implementation["compile_kind"],
                                 "compile" if language == "Java" else "syntax_check_only")
                for field in ("numeric_representation", "memory_management",
                              "access_semantics", "implementation_strategy"):
                    self.assertTrue(implementation.get(field), f"{language} missing {field}")

    def test_uninstrumented_metrics_have_explicit_reasons(self):
        self.assertEqual(set(UNAVAILABLE_METRIC_REASONS), {
            "allocation_count_reason", "allocated_bytes_reason", "copied_bytes_reason"
        })
        self.assertTrue(UNAVAILABLE_METRIC_REASONS["allocation_count_reason"].startswith("not_collected:"))
        self.assertIn("--allocation-diagnostics", UNAVAILABLE_METRIC_REASONS["allocation_count_reason"])
        self.assertTrue(UNAVAILABLE_METRIC_REASONS["allocated_bytes_reason"].startswith("not_collected:"))
        self.assertTrue(UNAVAILABLE_METRIC_REASONS["copied_bytes_reason"].startswith("not_instrumented:"))
        self.assertIn("--allocation-diagnostics", UNAVAILABLE_METRIC_REASONS["allocated_bytes_reason"])
        self.assertIn("semantic copy", UNAVAILABLE_METRIC_REASONS["copied_bytes_reason"])

    def test_allocation_stats_parser_accepts_exact_complete_summary(self):
        parsed = parse_allocation_stats(
            "warning\nHEAVEN_ALLOC_STATS allocation_count=12 allocated_bytes=4096 "
            "live_bytes=128 peak_live_bytes=2048 allocation_failures=0 copied_bytes=unavailable\n"
        )
        self.assertEqual(parsed["status"], "success")
        self.assertEqual(parsed["allocation_count"], 12)
        self.assertEqual(parsed["allocated_bytes"], 4096)
        self.assertEqual(parsed["live_bytes"], 128)
        self.assertEqual(parsed["peak_live_bytes"], 2048)
        self.assertEqual(parsed["allocation_failures"], 0)
        self.assertIsNone(parsed["copied_bytes"])

    def test_allocation_stats_parser_rejects_missing_duplicate_and_malformed_lines(self):
        self.assertEqual(parse_allocation_stats("")["status"], "missing")
        valid = ("HEAVEN_ALLOC_STATS allocation_count=1 allocated_bytes=2 live_bytes=1 "
                 "peak_live_bytes=2 allocation_failures=0 copied_bytes=unavailable")
        self.assertEqual(parse_allocation_stats(valid + "\n" + valid)["status"], "ambiguous")
        self.assertEqual(parse_allocation_stats(valid.replace("allocated_bytes=2", "allocated_bytes=no"))["status"], "malformed")
        self.assertEqual(parse_allocation_stats(valid.replace("copied_bytes=unavailable", "copied_bytes=0"))["status"], "malformed")
        self.assertEqual(parse_allocation_stats(valid.replace("allocation_count=1", "allocation_count=18446744073709551616"))["status"], "malformed")
        self.assertEqual(parse_allocation_stats(valid + " extra=1")["status"], "malformed")

    def test_allocation_diagnostic_uses_compiler_cli_not_standalone_qbe_binary(self):
        row = {
            "language": "Heaven",
            "compiler": "heaven-qbe",
            "compile_command": ["./zig-out/bin/heaven", "compile-qbe", "x.hvn", "-o", "x"],
            "run_command": ["./x"],
        }
        self.assertEqual(allocation_diagnostic_command(row), row["compile_command"])
        self.assertIsNone(allocation_diagnostic_command({
            "language": "Heaven", "compiler": "other", "compile_command": ["other"]
        }))
        self.assertIsNone(allocation_diagnostic_command({
            "language": "C", "compiler": "cc", "compile_command": ["cc"]
        }))

    def test_run_measured_can_set_environment_for_separate_diagnostic(self):
        result = run_measured(
            [sys.executable, "-c", "import os; print(os.environ.get('HEAVEN_ALLOC_STATS', ''))"],
            5, extra_env={"HEAVEN_ALLOC_STATS": "1"},
        )
        self.assertEqual(result["status"], "success")
        self.assertEqual(result["stdout"].strip(), "1")

    def test_metadata_survives_unavailable_toolchains(self):
        metadata = implementation_metadata(
            {"profile": "cold", "comparison_class": "descriptive"},
            {"numeric_representation": "i64", "memory_management": "allocator",
             "access_semantics": "volatile", "implementation_strategy": "loop",
             "runtime_engine": "V8"},
        )
        self.assertEqual(metadata["profile"], "cold")
        self.assertEqual(metadata["runtime_engine"], "V8")

    def test_command_output_captures_engine_probe(self):
        self.assertEqual(command_output([sys.executable, "-c", "print('engine-1')"]), "engine-1")

    def test_expands_classes_directory_for_jvm_adapters(self):
        command = expand(["javac", "-d", "{classes}", "{source}"],
                         {"classes": "/tmp/classes", "source": "/tmp/Main.java"})
        self.assertEqual(command, ["javac", "-d", "/tmp/classes", "/tmp/Main.java"])

    def test_p95_and_p99_require_minimum_sample_counts(self):
        samples = list(range(1, 101))
        self.assertEqual(percentile(samples[:20], 0.95), 19)
        self.assertIsNone(percentile(samples[:19], 0.95))
        self.assertEqual(percentile(samples + [101], 0.99), 100)
        self.assertIsNone(percentile(samples[:99], 0.99))

    def test_percentile_rejects_invalid_fraction(self):
        with self.assertRaises(ValueError):
            percentile([1, 2, 3], 1.0)

    def test_pareto_dominance_uses_three_independent_axes(self):
        best = {"wall_median_seconds": 1.0, "rss_median_kib": 10, "energy_median_uj": 20, "status": "success"}
        worse = {"wall_median_seconds": 2.0, "rss_median_kib": 20, "energy_median_uj": 30, "status": "success"}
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

    def test_reports_timeout(self):
        result = run_measured([sys.executable, "-c", "import time; time.sleep(2)"], 0.02)
        self.assertEqual(result["status"], "timeout")

    @unittest.skipUnless(hasattr(__import__("os"), "pidfd_open"), "pidfd API is unavailable")
    def test_wait4_poll_fallback_when_pidfd_open_fails(self):
        with mock.patch("run.os.pidfd_open", side_effect=OSError("pidfd unavailable")):
            result = run_measured([sys.executable, "-c", "import time; time.sleep(2)"], 0.02)
        self.assertEqual(result["status"], "timeout")

    @unittest.skipUnless(hasattr(__import__("os"), "pidfd_open") and hasattr(__import__("select"), "poll"), "Linux pidfd polling is unavailable")
    def test_pidfd_wait_avoids_millisecond_parent_polling(self):
        import os
        try:
            probe = os.pidfd_open(os.getpid(), 0)
        except OSError as exc:
            self.skipTest(f"pidfd_open unavailable: {exc}")
        else:
            os.close(probe)
        with mock.patch("run.time.sleep", side_effect=AssertionError("pidfd path must not poll")):
            result = run_measured([sys.executable, "-c", "print('pidfd')"], 5)
        self.assertEqual(result["status"], "success")
        self.assertEqual(result["stdout"].strip(), "pidfd")


if __name__ == "__main__":
    unittest.main()
