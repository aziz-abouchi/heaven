#!/usr/bin/env python3
"""Regression tests for benchmark metadata and optional sensor parsing."""

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "bench"))

import metrics  # noqa: E402


class BenchmarkMetricsTests(unittest.TestCase):
    def test_git_dirty_state_preserves_unavailable(self):
        self.assertIsNone(metrics.git_dirty_value(None))
        self.assertFalse(metrics.git_dirty_value(""))
        self.assertTrue(metrics.git_dirty_value(" M src/main.zig"))

    def test_command_version_rejects_nonzero_exit_diagnostics(self):
        failed = SimpleNamespace(
            returncode=2, stdout="", stderr="Unknown option: --version\n"
        )
        with patch.object(metrics.subprocess, "run", return_value=failed):
            self.assertIsNone(metrics.command_version(["zig", "version"]))

    def test_command_version_accepts_successful_version(self):
        succeeded = SimpleNamespace(returncode=0, stdout="0.15.2\n", stderr="")
        with patch.object(metrics.subprocess, "run", return_value=succeeded):
            self.assertEqual(metrics.command_version(["zig", "version"]), "0.15.2")

    def test_command_version_uses_stderr_when_successful_stdout_is_empty(self):
        succeeded = SimpleNamespace(
            returncode=0, stdout="", stderr="tool 1.2.3\n"
        )
        with patch.object(metrics.subprocess, "run", return_value=succeeded):
            self.assertEqual(
                metrics.command_version(["tool", "--version"]), "tool 1.2.3"
            )

    def test_zero_degree_temperature_is_a_real_measurement(self):
        record = {}
        metrics.parse_extra_stats(
            "temp debut : 0 C\ntemp fin : 0 C (delta 0 C)", record
        )
        self.assertIs(record["temperature_available"], True)
        self.assertEqual(record["temp_start_c"], 0.0)
        self.assertEqual(record["temp_end_c"], 0.0)
        self.assertEqual(record["temp_delta_c"], 0.0)

    def test_negative_temperature_is_parsed(self):
        record = {}
        metrics.parse_extra_stats(
            "temp debut : -2.5 C\ntemp fin : -1.5 C (delta 1.0 C)", record
        )
        self.assertIs(record["temperature_available"], True)
        self.assertEqual(record["temp_start_c"], -2.5)
        self.assertEqual(record["temp_end_c"], -1.5)

    def test_unavailable_energy_is_not_zero_energy(self):
        record = {"energy_available": None}
        metrics.parse_extra_stats("energy : indisponible", record)
        self.assertIs(record["energy_available"], False)
        self.assertNotIn("energy_total_uj", record)

    def test_zero_energy_delta_remains_a_measured_value(self):
        record = {}
        metrics.parse_extra_stats(
            "energy total : 0 uJ (0 uJ/run)", record
        )
        self.assertIs(record["energy_available"], True)
        self.assertEqual(record["energy_total_uj"], 0.0)
        self.assertEqual(record["energy_per_run_uj"], 0.0)

    def test_stats_reject_malformed_decimal_without_crashing(self):
        output = "(wall, 2 runs)\n min : 1..2 ms\n median : 2 ms\n"
        self.assertEqual(metrics.parse_stats(output, "wall"), {"median_ms": 2.0})


if __name__ == "__main__":
    unittest.main()
