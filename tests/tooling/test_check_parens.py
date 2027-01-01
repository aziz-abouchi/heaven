import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "check_parens.py"
SPEC = importlib.util.spec_from_file_location("check_parens", SCRIPT)
CHECK = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(CHECK)


class CheckParensTests(unittest.TestCase):
    def test_balanced_source_and_comment(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b"(f x) -- ))))\n"), (True, "x.hvn: OK"))

    def test_comment_marker_inside_string_is_not_comment(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b'(f "-- )")'), (True, "x.hvn: OK"))

    def test_escaped_quote_does_not_end_string(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b'(f "escaped \\" ) still string")'), (True, "x.hvn: OK"))

    def test_unmatched_close_reports_byte_column(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b"(f x))"), (False, "x.hvn:1:6: ')' non appariée"))

    def test_unmatched_open_reports_depth(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b"(f x"), (False, "x.hvn: déséquilibre — manque 1 ')'"))

    def test_unterminated_string_is_reported(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", b'(f "unterminated'), (False, "x.hvn: erreur: chaîne non terminée"))

    def test_unicode_columns_match_byte_scanner(self):
        self.assertEqual(CHECK.check_bytes("x.hvn", "é)".encode()), (False, "x.hvn:1:3: ')' non appariée"))

    def test_file_limit_is_enforced(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "large.hvn"
            path.write_bytes(b" " * (CHECK.MAX_SOURCE_BYTES + 1))
            self.assertFalse(CHECK.check(str(path)))


if __name__ == "__main__":
    unittest.main()
