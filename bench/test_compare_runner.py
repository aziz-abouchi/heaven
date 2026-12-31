"""Regression tests for exact child accounting in the GREEN & FAST runner."""

import importlib.util
import sys
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("compare") / "run.py"
SPEC = importlib.util.spec_from_file_location("heaven_bench_compare_run", MODULE_PATH)
RUNNER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUNNER)


@unittest.skipUnless(hasattr(RUNNER.os, "fork") and hasattr(RUNNER.os, "wait4"),
                     "wait4 child accounting is POSIX-only")
class Wait4AccountingTests(unittest.TestCase):
    def assert_rss_contract(self, sample):
        if sys.platform.startswith("linux"):
            self.assertEqual(sample["rss_source"], "wait4_ru_maxrss_direct_child_linux_kib")
            self.assertIsNotNone(sample["rss_peak_kib"])
            self.assertGreater(sample["rss_peak_kib"], 0)
        elif sys.platform == "darwin":
            self.assertEqual(sample["rss_source"], "wait4_ru_maxrss_direct_child_macos_bytes_to_kib")
            self.assertIsNotNone(sample["rss_peak_kib"])
            self.assertGreater(sample["rss_peak_kib"], 0)
        else:
            self.assertIsNone(sample["rss_source"])
            self.assertIsNone(sample["rss_peak_kib"])

    def test_short_lived_child_keeps_cpu_and_peak_rss(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c",
            "x = bytearray(8 * 1024 * 1024); sum(x); print('ready')"
        ], 5)
        self.assertEqual(sample["status"], "success")
        self.assertEqual(sample["stdout"].strip(), "ready")
        self.assertEqual(sample["cpu_source"], "wait4_rusage_direct_child")
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assert_rss_contract(sample)

    def test_timeout_still_returns_child_usage(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import time; time.sleep(2)"
        ], 0.05)
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["returncode"], -9)
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assert_rss_contract(sample)

    def test_child_completion_before_deadline_is_success(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import time; time.sleep(0.03); print(\"done\")"
        ], 1)
        self.assertEqual(sample["status"], "success")
        self.assertEqual(sample["stdout"].strip(), "done")

    def test_live_child_is_killed_after_deadline(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import time; time.sleep(0.08)"
        ], 0.02)
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["cpu_source"], "wait4_rusage_direct_child")
        self.assert_rss_contract(sample)

    def test_nonzero_exit_is_not_reported_as_success(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import sys; print('bad'); sys.exit(7)"
        ], 5)
        self.assertEqual(sample["status"], "failed")
        self.assertEqual(sample["returncode"], 7)
        self.assertEqual(sample["stdout"].strip(), "bad")


class FixtureContractTests(unittest.TestCase):
    def test_git_blob_hash_matches_known_fixture(self):
        self.assertEqual(RUNNER.git_blob_sha1(b"fixture\n"),
                         "ee8c1ee49b4799bbd170233915a897c19e3b55e1")

    def test_semantic_workload_contract_rejects_invalid_counts(self):
        valid_impl = {"language": "C", "compiler": "cc -O3", "source": "fixture.c",
                      "compile": ["cc", "-O3", "{source}", "-o", "{binary}"],
                      "run": ["{binary}"], "algorithmic_strategy": "iterative_loop",
                      "comparison_profile": "idiomatic", "algorithm_profile_id": None,
                      "source_git_blob_sha1": "0" * 40}
        valid = {"work_unit_name": "terms", "work_units_per_invocation": 10,
                 "comparison_profile": "idiomatic", "algorithm_profile_id": None,
                 "expected_stdout": "10", "implementations": [valid_impl]}
        self.assertEqual(RUNNER.validate_workload(valid), ("terms", 10))
        for count in (0, -1, True, 1.5, None):
            with self.assertRaises(ValueError):
                RUNNER.validate_workload(dict(valid, work_units_per_invocation=count))

    def test_semantic_throughput_is_distinct_from_invocation_rate(self):
        self.assertEqual(RUNNER.semantic_throughput(2_000_000, 0.5), 4_000_000)
        self.assertIsNone(RUNNER.semantic_throughput(2_000_000, None))
        self.assertIsNone(RUNNER.semantic_throughput(2_000_000, 0))


    def test_recursive_fibonacci_workload_has_reviewed_semantic_count(self):
        import json
        manifest = json.loads(RUNNER.DEFAULT_MANIFEST.read_text(encoding="utf-8"))
        workload = next(item for item in manifest["workloads"] if item["id"] == "fib_recursive_30")
        self.assertEqual(workload["expected_stdout"], "832040")
        self.assertEqual(workload["work_unit_name"], "recursive_calls")
        self.assertEqual(workload["work_units_per_invocation"], 2_692_537)
        self.assertGreaterEqual(len(workload["implementations"]), 4)
        self.assertEqual({item["algorithmic_strategy"] for item in workload["implementations"]},
                         {"non_tail_recursive"})

    def test_manifest_pins_every_current_fixture(self):
        import json
        manifest_path = RUNNER.DEFAULT_MANIFEST
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        for workload in manifest["workloads"]:
            RUNNER.validate_workload(workload)
            for impl in workload["implementations"]:
                source = RUNNER.ROOT / impl["source"]
                source_text = source.read_text(encoding="utf-8")
                self.assertEqual(RUNNER.git_blob_sha1(source.read_bytes()),
                                 impl["source_git_blob_sha1"], impl["source"])
                if impl["language"] == "Zig":
                    self.assertIn("std.fs.File.stdout().writeAll", source_text, impl["source"])
                    self.assertNotIn("std.debug.print", source_text, impl["source"])


    def test_workload_contract_rejects_non_object_implementations(self):
        valid_impl = {"language": "C", "compiler": "cc -O3", "source": "x.c",
                      "compile": ["cc", "-O3", "{source}", "-o", "{binary}"],
                      "run": ["{binary}"], "algorithmic_strategy": "iterative_loop",
                      "comparison_profile": "idiomatic", "algorithm_profile_id": None,
                      "source_git_blob_sha1": "0" * 40}
        base = {"work_unit_name": "terms", "work_units_per_invocation": 3,
                "comparison_profile": "idiomatic", "algorithm_profile_id": None,
                "expected_stdout": "3", "implementations": [valid_impl]}
        with self.assertRaises(ValueError):
            RUNNER.validate_workload([])
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(dict(base, implementations=[None]))
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(dict(base, implementations=[{"source": "x.hvn", "algorithmic_strategy": "iterative_loop"}]))
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(dict(base, implementations=[{"source": "x.hvn", "source_git_blob_sha1": "0" * 40}]))
        malformed = dict(base, implementations=[dict(valid_impl, language="")])
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(malformed)
        malformed = dict(base, implementations=[dict(valid_impl, compile=["cc"], run=[])])
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(malformed)
        empty_output = dict(base, expected_stdout="")
        self.assertEqual(RUNNER.validate_workload(empty_output), ("terms", 3))
        duplicate_language = dict(base, implementations=[valid_impl, dict(valid_impl, source="other.c")])
        with self.assertRaises(ValueError):
            RUNNER.validate_workload(duplicate_language)


    def test_fixture_paths_must_remain_inside_repository(self):
        with self.assertRaises(ValueError):
            RUNNER.resolve_fixture_path("../outside.c")
        with self.assertRaises(ValueError):
            RUNNER.resolve_fixture_path("/tmp/outside.c")
        self.assertEqual(RUNNER.resolve_fixture_path("bench/compare/programs/sum_squares.c"),
                         (RUNNER.ROOT / "bench/compare/programs/sum_squares.c").resolve())

    def test_changed_fixture_has_different_identity(self):
        self.assertNotEqual(RUNNER.git_blob_sha1(b"reviewed\n"),
                            RUNNER.git_blob_sha1(b"changed\n"))


class PairedComparisonTests(unittest.TestCase):
    def sample(self, index, wall, output_matches=True, status="success"):
        return {"index": index, "wall_seconds": wall,
                "output_matches": output_matches, "status": status}

    def test_pairs_by_round_and_reports_ratio_and_delta(self):
        left = [self.sample(0, 2.0), self.sample(1, 4.0), self.sample(2, 8.0)]
        right = [self.sample(0, 1.0), self.sample(1, 2.0), self.sample(2, 4.0)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 17)
        self.assertEqual(result["pair_count"], 3)
        self.assertEqual(result["paired_round_indices"], [0, 1, 2])
        self.assertEqual(result["left_over_right_wall_ratio_samples"], [2.0, 2.0, 2.0])
        self.assertEqual(result["wall_delta_samples_seconds"], [1.0, 2.0, 4.0])
        self.assertEqual(result["left_over_right_wall_ratio_median"], 2.0)
        self.assertEqual(result["wall_delta_median_seconds"], 2.0)
        self.assertEqual(result["ci_eligibility"], "insufficient_pairs")
        self.assertEqual(result["bootstrap_minimum_pair_count"], 101)
        self.assertIsNone(result["left_over_right_wall_ratio_median_bootstrap_ci95"])

    def test_bootstrap_ci_requires_at_least_101_valid_pairs(self):
        left = [self.sample(index, 2.0) for index in range(101)]
        right = [self.sample(index, 1.0) for index in range(101)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 17)
        self.assertEqual(result["pair_count"], 101)
        self.assertEqual(result["ci_eligibility"], "eligible")
        self.assertIsNotNone(result["left_over_right_wall_ratio_median_bootstrap_ci95"])
        self.assertIsNotNone(result["wall_delta_median_bootstrap_ci95_seconds"])

    def test_rejects_mismatched_rounds_and_invalid_samples(self):
        left = [self.sample(0, 2.0), self.sample(1, 3.0),
                self.sample(2, 4.0, output_matches=False), self.sample(3, 5.0, status="failed")]
        right = [self.sample(0, 1.0), self.sample(2, 2.0), self.sample(4, 3.0)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 19)
        self.assertEqual(result["pair_count"], 1)
        self.assertEqual(result["paired_round_indices"], [0])
        self.assertIsNone(result["wall_delta_median_bootstrap_ci95_seconds"])

    def test_nonpositive_or_nonfinite_durations_are_excluded(self):
        left = [self.sample(0, 0.0), self.sample(1, float("inf"))]
        right = [self.sample(0, 1.0), self.sample(1, 1.0)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 23)
        self.assertEqual(result["pair_count"], 0)
        self.assertIsNone(result["left_over_right_wall_ratio_median"])

    def test_duplicate_round_ids_are_discarded_not_overwritten(self):
        left = [self.sample(0, 2.0), self.sample(0, 3.0), self.sample(1, 4.0)]
        right = [self.sample(0, 1.0), self.sample(1, 2.0)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 29)
        self.assertEqual(result["pair_count"], 1)
        self.assertEqual(result["paired_round_indices"], [1])
        self.assertEqual(result["left_over_right_wall_ratio_samples"], [2.0])

    def test_boolean_duration_is_not_a_numeric_measurement(self):
        left = [self.sample(0, True), self.sample(1, 2.0)]
        right = [self.sample(0, 1.0), self.sample(1, 1.0)]
        result = RUNNER.paired_wall_comparison(left, right, 1000, 31)
        self.assertEqual(result["pair_count"], 1)
        self.assertEqual(result["paired_round_indices"], [1])


if __name__ == "__main__":
    unittest.main()
