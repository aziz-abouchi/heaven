#!/usr/bin/env python3
"""Regression tests for exact per-child benchmark resource accounting."""

import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bench" / "compare"))

from run import run_measured  # noqa: E402


@unittest.skipUnless(sys.platform.startswith("linux") and hasattr(os, "wait4"),
                     "Linux wait4 accounting is platform-specific")
class Wait4AccountingTests(unittest.TestCase):
    def test_short_lived_child_has_exact_resource_metadata(self):
        sample = run_measured(
            [sys.executable, "-c", "import sys; sys.stdout.write('ok')"],
            timeout=5,
        )
        self.assertEqual(sample["status"], "success")
        self.assertEqual(sample["stdout"], "ok")
        self.assertEqual(sample["cpu_accounting"], "wait4_rusage")
        self.assertEqual(sample["rss_accounting"], "wait4_ru_maxrss")
        self.assertEqual(sample["accounting_scope"], "direct_child")
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assertGreater(sample["rss_peak_kib"], 0)

    def test_timeout_still_collects_reaped_child_usage(self):
        sample = run_measured(
            [sys.executable, "-c", "import time; time.sleep(10)"],
            timeout=0.05,
        )
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["cpu_accounting"], "wait4_rusage")
        self.assertEqual(sample["rss_accounting"], "wait4_ru_maxrss")
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assertGreater(sample["rss_peak_kib"], 0)

    def test_child_reaped_after_deadline_is_still_a_timeout(self):
        sample = run_measured(
            [sys.executable, "-c", "import time; time.sleep(0.08)"],
            timeout=0.02,
        )
        self.assertEqual(sample["status"], "timeout")
        self.assertEqual(sample["cpu_accounting"], "wait4_rusage")
        self.assertEqual(sample["rss_accounting"], "wait4_ru_maxrss")

    def test_nonzero_exit_keeps_resource_measurements(self):
        sample = run_measured(
            [sys.executable, "-c", "raise SystemExit(23)"],
            timeout=5,
        )
        self.assertEqual(sample["status"], "failed")
        self.assertEqual(sample["returncode"], 23)
        self.assertIsNotNone(sample["cpu_seconds"])
        self.assertGreater(sample["rss_peak_kib"], 0)


if __name__ == "__main__":
    unittest.main()
