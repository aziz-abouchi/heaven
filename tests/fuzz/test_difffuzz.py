#!/usr/bin/env python3
"""Unit tests for differential-fuzzer result classification."""
import unittest
import difffuzz


class ClassifyTests(unittest.TestCase):
    def test_equal_values(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "42"), "mir": ("val", "42"), "qbe": ("val", "42")
        }), "OK")

    def test_different_values(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "42"), "mir": ("val", "43"), "qbe": ("val", "42")
        }), "DIVERGE")

    def test_ast_symbolic_output(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "(+ 1 2)"), "mir": ("val", "3"), "qbe": ("val", "3")
        }), "AST_SYM")

    def test_ast_rejection_is_not_symbolic_output(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("rej", "type error"), "mir": ("val", "3"), "qbe": ("val", "3")
        }), "REJECT")

    def test_mir_rejection_is_not_a_divergence(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "3"), "mir": ("rej", "unsupported"), "qbe": ("val", "3")
        }), "REJECT")

    def test_crash_takes_precedence(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "3"), "mir": ("crash", "timeout"), "qbe": ("val", "3")
        }), "CRASH")

    def test_no_integer_result_is_generator_issue(self):
        self.assertEqual(difffuzz.classify({
            "ast": ("val", "not-an-integer"), "mir": ("val", "also-not-an-integer")
        }), "GEN_BAD")


if __name__ == "__main__":
    unittest.main()
