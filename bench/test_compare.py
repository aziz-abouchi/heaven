import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from run import command_output, energy_delta, expand, implementation_metadata, is_dominated, observed_output, pareto_axes, percentile, run_measured


class GreenFastHarnessTests(unittest.TestCase):
    def test_manifest_java_and_node_adapters_have_sources_and_explicit_compile_kind(self):
        root = Path(__file__).resolve().parents[1]
        manifest_path = root / "bench" / "compare" / "manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["schema_version"], 1)
        self.assertEqual(len(manifest["workloads"]), 2)
        for workload in manifest["workloads"]:
            self.assertIn("profile", workload)
            self.assertIn("comparison_class", workload)
            self.assertTrue(workload["comparability_notes"])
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
                self.assertIn("runtime_engine", implementation)
                if language == "JavaScript (Node.js)":
                    self.assertTrue(implementation.get("engine_version_command"))
                expected_kind = "compile" if language == "Java" else "syntax_check_only"
                self.assertEqual(implementation["compile_kind"], expected_kind)
                for field in ("numeric_representation", "memory_management", "access_semantics", "implementation_strategy"):
                    self.assertTrue(implementation.get(field), f"{language} missing {field}")

    def test_implementation_metadata_survives_unavailable_toolchains(self):
        metadata = implementation_metadata(
            {"profile": "cold", "comparison_class": "descriptive"},
            {"numeric_representation": "i64", "memory_management": "allocator",
             "access_semantics": "volatile", "implementation_strategy": "loop",
             "runtime_engine": "V8"},
        )
        self.assertEqual(metadata["profile"], "cold")
        self.assertEqual(metadata["runtime_engine"], "V8")
        self.assertEqual(metadata["numeric_representation"], "i64")

    def test_command_output_captures_engine_probe(self):
        self.assertEqual(command_output([sys.executable, "-c", "print('engine-1')"]), "engine-1")

    def test_expands_classes_directory_for_jvm_adapters(self):
        command = expand(["javac", "-d", "{classes}", "{source}"],
                         {"classes": "/tmp/classes", "source": "/tmp/Main.java"})
        self.assertEqual(command, ["javac", "-d", "/tmp/classes", "/tmp/Main.java"])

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


if __name__ == "__main__":
    unittest.main()
