import os
import unittest

from bench.compare.run import build_environment


class BenchmarkMirOptimizationContractTests(unittest.TestCase):
    def test_flag_is_build_only_and_scoped_to_heaven(self):
        before = os.environ.get("HEAVEN_MIR_CONST_FOLD")
        env = build_environment({"language": "Heaven"}, True)
        self.assertIsNotNone(env)
        self.assertEqual("1", env["HEAVEN_MIR_CONST_FOLD"])
        self.assertEqual(before, os.environ.get("HEAVEN_MIR_CONST_FOLD"))

    def test_baseline_explicitly_removes_inherited_optimizer_flag(self):
        original = os.environ.get("HEAVEN_MIR_CONST_FOLD")
        try:
            os.environ["HEAVEN_MIR_CONST_FOLD"] = "1"
            env = build_environment({"language": "Heaven"}, False)
            self.assertIsNotNone(env)
            self.assertNotIn("HEAVEN_MIR_CONST_FOLD", env)
            self.assertEqual("1", os.environ["HEAVEN_MIR_CONST_FOLD"])
        finally:
            if original is None:
                os.environ.pop("HEAVEN_MIR_CONST_FOLD", None)
            else:
                os.environ["HEAVEN_MIR_CONST_FOLD"] = original

    def test_other_languages_never_receive_heaven_optimizer_flag(self):
        for language in ("C", "Rust", "Zig", "Go", "Java", "Node.js"):
            with self.subTest(language=language):
                self.assertIsNone(build_environment({"language": language}, True))


if __name__ == "__main__":
    unittest.main()
