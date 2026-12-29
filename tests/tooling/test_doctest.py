"""Unit tests for book doctest extraction and target selection."""
import importlib.util
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "doctest.py"
SPEC = importlib.util.spec_from_file_location("heaven_doctest", SCRIPT)
DOCTEST = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(DOCTEST)


class DoctestExtractionTests(unittest.TestCase):
    def write_markdown(self, directory: Path, content: str) -> Path:
        path = directory / "chapter.md"
        path.write_text(content, encoding="utf-8")
        return path

    def test_extracts_commands_and_continuation_lines(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_markdown(
                Path(tmp),
                "    heaven> add 1 2\n"
                "      |> show\n"
                "    heaven> add 3 4\n",
            )
            self.assertEqual(
                DOCTEST.extract_commands(path),
                ["add 1 2\n|> show", "add 3 4"],
            )

    def test_skip_range_excludes_commands_until_closing_marker(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_markdown(
                Path(tmp),
                "    heaven> first\n"
                "<!-- doctest: skip -->\n"
                "    heaven> skipped_one\n"
                "    heaven> skipped_two\n"
                "<!-- /doctest -->\n"
                "    heaven> last\n",
            )
            self.assertEqual(DOCTEST.extract_commands(path), ["first", "last"])

    def test_skip_file_excludes_every_command(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_markdown(
                Path(tmp),
                "<!-- doctest: skip-file -->\n"
                "    heaven> not_run\n",
            )
            self.assertEqual(DOCTEST.extract_commands(path), [])

    def test_missing_explicit_target_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            present = Path(tmp) / "present.md"
            present.write_text("no commands", encoding="utf-8")
            absent = Path(tmp) / "absent.md"
            self.assertEqual(DOCTEST.missing_targets([present, absent]), [absent])

    def test_existing_targets_are_not_reported_missing(self):
        with tempfile.TemporaryDirectory() as tmp:
            present = Path(tmp) / "present.md"
            present.write_text("no commands", encoding="utf-8")
            self.assertEqual(DOCTEST.missing_targets([present]), [])

    def test_nonzero_repl_exit_is_a_failure_even_without_error_marker(self):
        completed = DOCTEST.subprocess.CompletedProcess(
            args=["heaven", "repl"], returncode=7, stdout="unexpected exit", stderr=""
        )
        with patch.object(DOCTEST.subprocess, "run", return_value=completed):
            output, errors = DOCTEST.run_session(["1 + 1"])
        self.assertEqual(output, "unexpected exit")
        self.assertEqual(len(errors), 1)
        self.assertIn("status 7", errors[0][2])


if __name__ == "__main__":
    unittest.main()
