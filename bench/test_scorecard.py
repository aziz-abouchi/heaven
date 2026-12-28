import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "compare"))
from scorecard import bootstrap_median_ci, shuffled_rounds, run_scorecard_sample


class ScorecardTests(unittest.TestCase):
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
