import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from run import energy_availability, energy_delta, is_dominated, observed_output, pareto_axes, percentile, run_measured


class GreenFastHarnessTests(unittest.TestCase):
    def test_energy_counter_wraparound(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package"}
        self.assertEqual(energy_delta(before, after), 25)

    def test_unavailable_energy_stays_unavailable(self):
        self.assertIsNone(energy_delta(None, {"value_uj": 10}))

    def test_energy_counter_domain_mismatch_is_rejected(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package-1"}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_counter_range_mismatch_is_rejected(self):
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package"}
        after = {"value_uj": 15, "max_uj": 2000, "domain": "package"}
        self.assertIsNone(energy_delta(before, after))

    def test_energy_availability_distinguishes_invalid_and_unsupported(self):
        self.assertEqual(energy_availability(None, {"value_uj": 1}), "unsupported")
        before = {"value_uj": 990, "max_uj": 1000, "domain": "package-0"}
        after = {"value_uj": 15, "max_uj": 1000, "domain": "package-1"}
        self.assertEqual(energy_availability(before, after), "invalid")

    def test_energy_rejects_out_of_range_values(self):
        invalid = [
            ({"value_uj": -1, "max_uj": 1000, "domain": "package"},
             {"value_uj": 10, "max_uj": 1000, "domain": "package"}),
            ({"value_uj": 10, "max_uj": 1000, "domain": "package"},
             {"value_uj": 1000, "max_uj": 1000, "domain": "package"}),
            ({"value_uj": 10, "max_uj": 0, "domain": "package"},
             {"value_uj": 20, "max_uj": 0, "domain": "package"}),
        ]
        for before, after in invalid:
            with self.subTest(before=before, after=after):
                self.assertIsNone(energy_delta(before, after))

    def test_energy_requires_stable_nonempty_domain(self):
        for domain in (None, ""):
            with self.subTest(domain=domain):
                before = {"value_uj": 1, "max_uj": 100, "domain": domain}
                after = {"value_uj": 2, "max_uj": 100, "domain": domain}
                self.assertIsNone(energy_delta(before, after))

    def test_energy_without_range_accepts_only_monotonic_samples(self):
        before = {"value_uj": 10, "max_uj": None, "domain": "package"}
        self.assertEqual(energy_delta(before, {**before, "value_uj": 15}), 5)
        self.assertIsNone(energy_delta(before, {**before, "value_uj": 2}))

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
        provenance = result["metric_provenance"]
        self.assertEqual(provenance["wall_seconds"]["scope"], "process_lifecycle")
        self.assertEqual(provenance["cpu_seconds"]["scope"], "process")
        self.assertEqual(provenance["rss_peak_kib"]["scope"], "process")
        self.assertEqual(provenance["energy_package_uj"]["scope"], "device_domain")
        self.assertIn(provenance["energy_package_uj"]["availability"],
                      {"measured", "unsupported", "invalid"})

    def test_reports_timeout(self):
        result = run_measured([sys.executable, "-c", "import time; time.sleep(2)"], 0.02)
        self.assertEqual(result["status"], "timeout")


if __name__ == "__main__":
    unittest.main()
