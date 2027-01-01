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

    def test_disabled_profile_inherits_default_environment(self):
        self.assertIsNone(build_environment({"language": "Heaven"}, False))

    def test_other_languages_never_receive_heaven_optimizer_flag(self):
        for language in ("C", "Rust", "Zig", "Go", "Java", "Node.js"):
            with self.subTest(language=language):
                self.assertIsNone(build_environment({"language": language}, True))


if __name__ == "__main__":
    unittest.main()
