import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from run import (energy_delta, is_dominated, observed_output, pareto_axes, percentile,
                 run_measured, semantic_throughput, validate_workload)


class GreenFastHarnessTests(unittest.TestCase):

    def test_workload_requires_positive_semantic_work_units(self):
        workload = {"work_unit_name": "items", "work_units_per_invocation": 10,
                    "implementations": [{"language": "C"}]}
        self.assertEqual(validate_workload(workload), ("items", 10))
        for invalid in (0, -1, True, 1.5, None):
            broken = dict(workload, work_units_per_invocation=invalid)
            with self.assertRaises(ValueError):
                validate_workload(broken)

    def test_semantic_throughput_uses_declared_work_and_median_duration(self):
        self.assertEqual(semantic_throughput(2_000_000, 0.5), 4_000_000)
        self.assertIsNone(semantic_throughput(2_000_000, None))
        self.assertIsNone(semantic_throughput(2_000_000, 0))

    def test_workload_requires_named_unit_and_implementation(self):
        base = {"work_unit_name": "items", "work_units_per_invocation": 10,
                "implementations": [{"language": "C"}]}
        for broken in (dict(base, work_unit_name=" "),
                       dict(base, implementations=[])):
            with self.assertRaises(ValueError):
                validate_workload(broken)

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

    def test_p95_uses_nearest_rank(self):
        self.assertEqual(percentile(list(range(1, 21)), 0.95), 19)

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
