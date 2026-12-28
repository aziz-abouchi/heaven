import importlib.util
import os
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

MODULE_PATH = Path(__file__).resolve().parents[1] / "scripts" / "docgen.py"
SPEC = importlib.util.spec_from_file_location("heaven_docgen", MODULE_PATH)
DOCGEN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(DOCGEN)


class DocgenSummaryTests(unittest.TestCase):
    def test_parses_valid_zig_summary(self):
        self.assertEqual(DOCGEN.parse_zig_test_summary("12/12 tests passed"), (12, 12))

    def test_rejects_missing_or_invalid_zig_summary(self):
        for output in ("", "tests passed", "0/0 tests passed", "13/12 tests passed"):
            with self.subTest(output=output):
                self.assertIsNone(DOCGEN.parse_zig_test_summary(output))

    def test_sums_valid_heaven_file_totals(self):
        output = "Total: 4 / 4\nTotal: 8 / 9\n"
        self.assertEqual(DOCGEN.parse_heaven_test_totals(output), (12, 13))

    def test_accepts_empty_files_when_aggregate_contains_tests(self):
        output = "Total: 0 / 0\nTotal: 3 / 3\n"
        self.assertEqual(DOCGEN.parse_heaven_test_totals(output), (3, 3))

    def test_rejects_missing_or_invalid_heaven_totals(self):
        invalid = ("", "Total: 0 / 0", "Total: 5 / 4", "Total: 2 / 0")
        for output in invalid:
            with self.subTest(output=output):
                self.assertIsNone(DOCGEN.parse_heaven_test_totals(output))

    def test_docgen_timeout_must_be_positive_integer(self):
        for value in ("0", "-1", "abc"):
            with self.subTest(value=value), patch.dict(os.environ, {
                "HEAVEN_DOCGEN_COMMAND_TIMEOUT": value
            }):
                with self.assertRaises(ValueError):
                    DOCGEN.command_timeout()

    def test_timeout_is_recorded_as_failure_and_preserves_output(self):
        DOCGEN.EXIT_CODES.clear()
        timeout = subprocess.TimeoutExpired(["zig"], 1, output=b"partial", stderr=b"timeout")
        with patch.object(DOCGEN.subprocess, "run", side_effect=timeout), patch.dict(
            os.environ, {"HEAVEN_DOCGEN_COMMAND_TIMEOUT": "1"}
        ):
            output = DOCGEN.sh("zig", "build", "test")
        self.assertEqual(DOCGEN.EXIT_CODES["zig build test"], 124)
        self.assertIn("partial", output)
        self.assertIn("timed out", output)

    def test_loads_complete_commit_bound_test_evidence(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "commit").write_text("abc123\n", encoding="utf-8")
            (root / "complete").touch()
            fixtures = {
                "zig-test": "zig-test.log",
                "test-regression": "test-regression.log",
                "test-files": "test-files.log",
            }
            for marker, filename in fixtures.items():
                (root / f"{marker}.ok").touch()
                (root / filename).write_text(f"{marker} output", encoding="utf-8")
            git_result = subprocess.CompletedProcess(["git"], 0, stdout="abc123\n")
            with patch.object(DOCGEN.subprocess, "run", return_value=git_result):
                loaded = DOCGEN.load_test_evidence(root)
        self.assertEqual(set(loaded), set(fixtures))
        self.assertEqual(loaded["zig-test"], "zig-test output")

    def test_rejects_test_evidence_from_another_commit(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "commit").write_text("old-commit\n", encoding="utf-8")
            (root / "complete").touch()
            for marker, filename in (
                ("zig-test", "zig-test.log"),
                ("test-regression", "test-regression.log"),
                ("test-files", "test-files.log"),
            ):
                (root / f"{marker}.ok").touch()
                (root / filename).write_text("summary", encoding="utf-8")
            git_result = subprocess.CompletedProcess(["git"], 0, stdout="current-commit\n")
            with patch.object(DOCGEN.subprocess, "run", return_value=git_result):
                with self.assertRaisesRegex(ValueError, "different commit"):
                    DOCGEN.load_test_evidence(root)


if __name__ == "__main__":
    unittest.main()
