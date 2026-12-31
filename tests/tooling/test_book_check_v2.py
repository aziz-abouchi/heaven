"""Regression tests for the v2 book checker error paths."""
import importlib.util
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "book_check_v2.py"
SPEC = importlib.util.spec_from_file_location("heaven_book_check_v2", SCRIPT)
BOOK_CHECK = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(BOOK_CHECK)


class McpErrorReportingTests(unittest.TestCase):
    def test_mcp_transport_errors_keep_expected_case_and_do_not_raise(self):
        def fake_run(command, **kwargs):
            if command[-1] == "mcp" and '"statement"' in kwargs.get("input", ""):
                raise OSError("simulated MCP transport failure")
            return subprocess.CompletedProcess(command, 0, stdout="", stderr="")

        with patch.object(BOOK_CHECK.subprocess, "run", side_effect=fake_run):
            results = BOOK_CHECK.check_mcp_prove(timeout=1)

        cases = results[:4]
        self.assertEqual(len(cases), 4)
        for name, expected, actual, passed in cases:
            self.assertIn(name, {
                "simplify_true",
                "simplify_false",
                "reflexivity_nontrivial",
                "induction_prototype",
            })
            self.assertEqual(expected["proved"], False)
            self.assertIsInstance(expected["accepted"], bool)
            self.assertIn("simulated MCP transport failure", actual)
            self.assertFalse(passed)

        self.assertEqual(results[4], ("prove_no_statement", "no_panic", "ok", True))
        self.assertEqual(results[5], ("registry_24", "exit_0", "exit_0", True))


if __name__ == "__main__":
    unittest.main()
