#!/usr/bin/env python3
"""Unit tests for canonical MIR/QBE/WASM differential classification."""
import unittest
import difffuzz


class ClassifyTests(unittest.TestCase):
    def test_equal_values(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("val", "42"), "qbe": ("val", "42")
        }), "OK")

    def test_different_values(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("val", "42"), "qbe": ("val", "43")
        }), "DIVERGE")

    def test_mir_symbolic_output_is_not_a_value(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("val", "(+ 1 2)"), "qbe": ("val", "3")
        }), "MIR_SYM")

    def test_mir_rejection_is_not_a_divergence(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("rej", "unsupported"), "qbe": ("val", "3")
        }), "REJECT")

    def test_crash_takes_precedence(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("crash", "timeout"), "qbe": ("val", "3")
        }), "CRASH")

    def test_no_integer_result_is_generator_issue(self):
        self.assertEqual(difffuzz.classify({
            "mir": ("val", "not-an-integer")
        }), "GEN_BAD")


if __name__ == "__main__":
    unittest.main()
