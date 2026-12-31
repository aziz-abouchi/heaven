from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "benchmark-campaign.yml"
CI = ROOT / ".github" / "workflows" / "ci.yml"


class BenchmarkCodegenContractTests(unittest.TestCase):
    def test_capture_step_is_present_and_fail_closed(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        required = (
            "name: Capture QBE codegen evidence",
            "fib_recursive memory_touch",
            "vendor/qbe-1.3/qbe",
            "objdump -dr",
            "sha256sum -c SHA256SUMS",
            "unexpected __peek_int64/__poke_int64 helper call remains",
            "missing expected indexed i64 QBE operation",
            "'=l mul .*?, 8'",
            "'=l loadl '",
            "'storel '",
            "toolchain.txt",
            "repository_commit=",
            "repository_tree_sha=",
            "qbe_binary_sha256=",
        )
        for marker in required:
            with self.subTest(marker=marker):
                self.assertIn(marker, workflow)
        self.assertNotIn("qbe_submodule=", workflow)
        self.assertNotIn("qbe_sha256=", workflow)

    def test_backend_changes_trigger_a_fresh_campaign(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        for path in ("src/backend/mir_qbe.zig", "src/core/mir/compile.zig", "src/core/mir/types.zig"):
            with self.subTest(path=path):
                self.assertIn(path, workflow)

    def test_capture_runs_before_artifact_upload(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        capture = workflow.index("name: Capture QBE codegen evidence")
        upload = workflow.index("name: Upload raw campaign")
        self.assertLess(capture, upload)

    def test_static_ci_runs_this_contract(self):
        ci = CI.read_text(encoding="utf-8")
        self.assertIn("Benchmark codegen evidence contract", ci)
        self.assertIn("python3 -m unittest discover -s tests -p 'test_benchmark_codegen_contract.py' -v", ci)


if __name__ == "__main__":
    unittest.main()
