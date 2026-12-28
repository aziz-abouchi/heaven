import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from scorecard import (bootstrap_median_ci, checked_energy_delta, shuffled_rounds,
                       run_scorecard_sample, resolve_source_path, validate_manifest)


class ScorecardTests(unittest.TestCase):
    def test_manifest_validation_requires_suite_name(self):
        manifest = {"schema_version": 1, "workloads": [{
            "id": "w1", "expected_stdout": "42", "implementations": [{
                "language": "C", "source": "bench/a.c",
                "compile": ["cc", "a.c"], "run": ["./a"]
            }]
        }]}
        self.assertTrue(any("suite name" in error for error in validate_manifest(manifest)))

    def test_source_resolution_rejects_symlink_escape(self):
        import tempfile
        with tempfile.TemporaryDirectory() as outer:
            root = Path(outer) / "repo"
            outside = Path(outer) / "outside.c"
            root.mkdir()
            outside.write_text("int main(void) { return 0; }", encoding="utf-8")
            (root / "escape.c").symlink_to(outside)
            with self.assertRaisesRegex(ValueError, "outside the repository root"):
                resolve_source_path(root, "escape.c")

    def test_source_resolution_accepts_repository_file(self):
        import tempfile
        with tempfile.TemporaryDirectory() as outer:
            root = Path(outer)
            source = root / "inside.c"
            source.write_text("int main(void) { return 0; }", encoding="utf-8")
            self.assertEqual(resolve_source_path(root, "inside.c"), source.resolve())

    def test_manifest_validation_accepts_unique_workloads_and_languages(self):
        manifest = {"schema_version": 1, "workloads": [{
            "id": "w1", "expected_stdout": "42", "implementations": [{
                "language": "C", "source": "bench/a.c",
                "compile": ["cc", "a.c"], "run": ["./a"]
            }]
        }]}
        self.assertEqual(validate_manifest(manifest), [])

    def test_manifest_validation_rejects_duplicate_language_and_path_escape(self):
        impl = {"language": "C", "source": "../outside.c",
                "compile": ["cc"], "run": ["./a"]}
        manifest = {"schema_version": 1, "workloads": [{
            "id": "w1", "expected_stdout": "42",
            "implementations": [impl, dict(impl)]
        }]}
        errors = validate_manifest(manifest)
        self.assertTrue(any("unique" in error for error in errors))
        self.assertTrue(any("repository-relative" in error for error in errors))

    def test_manifest_validation_rejects_non_object_root(self):
        self.assertTrue(validate_manifest([]))

    def test_round_order_is_reproducible(self):
        names = ["Heaven", "C", "C++", "Rust", "Zig", "Go"]
        self.assertEqual(shuffled_rounds(names, 8, 17), shuffled_rounds(names, 8, 17))

    def test_each_round_contains_each_implementation_once(self):
        names = ["Heaven", "C", "Rust", "Zig"]
        for order in shuffled_rounds(names, 12, 9):
            self.assertEqual(sorted(order), sorted(names))
            self.assertEqual(len(order), len(set(order)))

    def test_round_orders_are_not_all_identical(self):
        orders = shuffled_rounds(["A", "B", "C", "D"], 12, 99)
        self.assertGreater(len({tuple(order) for order in orders}), 1)

    def test_energy_counter_requires_stable_domain_and_range(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package-0"}
        self.assertEqual(checked_energy_delta(before, after), (25, "measured"))
        changed_domain = dict(after, domain="package-1")
        self.assertEqual(checked_energy_delta(before, changed_domain), (None, "invalid"))
        changed_range = dict(after, max_uj=2000)
        self.assertEqual(checked_energy_delta(before, changed_range), (None, "invalid"))
        self.assertEqual(checked_energy_delta(None, after), (None, "unsupported"))

    def test_energy_counter_rejects_out_of_range_values(self):
        before = {"value_uj": 1000, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 5, "max_uj": 1000, "domain": "package-0"}
        self.assertEqual(checked_energy_delta(before, after), (None, "invalid"))
    def test_bootstrap_interval_is_deterministic(self):
        values = [1.0, 1.1, 0.9, 1.05, 0.95, 1.02, 0.98]
        self.assertEqual(bootstrap_median_ci(values, 123), bootstrap_median_ci(values, 123))

    def test_bootstrap_interval_rejects_small_samples(self):
        self.assertIsNone(bootstrap_median_ci([1.0, 2.0, 3.0, 4.0], 123))

    def test_short_lived_child_cpu_uses_wait_accounting(self):
        result = run_scorecard_sample([sys.executable, "-c", "sum(i*i for i in range(500000))"], 5)
        self.assertEqual(result["status"], "success")
        self.assertIsNotNone(result["cpu_seconds"])
        self.assertGreater(result["cpu_seconds"], 0)
        self.assertEqual(result["cpu_scope"], "child_process_and_waited_descendants")

if __name__ == "__main__":
    unittest.main()
