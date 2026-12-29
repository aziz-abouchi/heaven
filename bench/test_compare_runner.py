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
    def test_short_lived_child_keeps_cpu_and_peak_rss(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c",
            "x = bytearray(8 * 1024 * 1024); sum(x); print('ready')"
        ], 5)
        self.assertEqual(sample["status"], "success")
        self.assertEqual(sample["stdout"].strip(), "ready")
        self.assertEqual(sample["cpu_source"], "wait4_rusage_direct_child")
        self.assertEqual(sample["rss_source"], "wait4_ru_maxrss_direct_child_linux_kib")
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assertIsNotNone(sample["rss_peak_kib"])
        self.assertGreater(sample["rss_peak_kib"], 0)

    def test_timeout_still_returns_child_usage(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import time; time.sleep(2)"
        ], 0.05)
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["returncode"], -9)
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assertIsNotNone(sample["rss_peak_kib"])

    def test_child_reaped_after_deadline_is_still_a_timeout(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import time; time.sleep(0.08)"
        ], 0.02)
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["cpu_source"], "wait4_rusage_direct_child")
        self.assertEqual(sample["rss_source"], "wait4_ru_maxrss_direct_child_linux_kib")

    def test_nonzero_exit_is_not_reported_as_success(self):
        sample = RUNNER.run_measured([
            sys.executable, "-c", "import sys; print('bad'); sys.exit(7)"
        ], 5)
        self.assertEqual(sample["status"], "failed")
        self.assertEqual(sample["returncode"], 7)
        self.assertEqual(sample["stdout"].strip(), "bad")


if __name__ == "__main__":
    unittest.main()
