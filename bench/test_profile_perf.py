"""Tests for the optional Linux perf diagnostics wrapper."""

import importlib.util
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("compare") / "profile_perf.py"
SPEC = importlib.util.spec_from_file_location("heaven_profile_perf", MODULE_PATH)
PROFILE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PROFILE)


class PerfOutputTests(unittest.TestCase):
    def test_csv_rows_are_preserved_without_numeric_guessing(self):
        rows = PROFILE.parse_counter_output(
            "1,234,,cycles,100.00,100.00%\n"
            "<not supported>,,cache-misses,0,0.00%\n"
            "# comment\n"
        )
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["fields"][0], "1234")
        self.assertIn("<not supported>", rows[1]["fields"])

    def test_empty_output_is_empty(self):
        self.assertEqual(PROFILE.parse_counter_output(""), [])

    def test_perf_command_keeps_arguments_without_shell(self):
        command = PROFILE.build_perf_command(
            "/usr/bin/perf", ("cycles", "instructions"), "/tmp/counters.csv",
            ["/tmp/a program", "--flag", "value"],
        )
        self.assertEqual(command[-4:], ["--", "/tmp/a program", "--flag", "value"])
        self.assertIn("cycles,instructions", command)

    def test_run_command_reports_nonzero_exit(self):
        import sys
        sample = PROFILE.run_command([sys.executable, "-c", "raise SystemExit(7)"], 5)
        self.assertEqual(sample["status"], "failed")
        self.assertEqual(sample["returncode"], 7)

    def test_run_command_kills_process_group_on_timeout(self):
        import sys
        sample = PROFILE.run_command(
            [sys.executable, "-c", "import time; time.sleep(2)"], 0.02
        )
        self.assertEqual(sample["status"], "timeout")
        self.assertIsNotNone(sample["returncode"])

    def test_run_command_captures_output(self):
        import sys
        sample = PROFILE.run_command([sys.executable, "-c", "print('ready')"], 5)
        self.assertEqual(sample["status"], "success")
        self.assertEqual(sample["stdout"], "ready\n")


if __name__ == "__main__":
    unittest.main()
