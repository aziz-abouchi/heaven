from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "benchmark-campaign.yml"
CI = ROOT / ".github" / "workflows" / "ci.yml"


class BenchmarkCodegenEvidenceTests(unittest.TestCase):
    def test_capture_step_preserves_ssa_qbe_object_and_disassembly(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        required = (
            "name: Capture QBE codegen evidence",
            "for workload in fib_recursive memory_touch",
            "vendor/qbe-1.3/qbe",
            "compile-qbe",
            '"$CODEGEN_DIR/$workload.ssa"',
            '"$CODEGEN_DIR/$workload.qbe.s"',
            "objdump -dr",
            "repository_commit=",
            "repository_tree_sha=",
            "qbe_binary_sha256=",
            "toolchain.txt",
            "name: Profile Fibonacci QBE executable with perf (diagnostic only)",
            "continue-on-error: true",
            "bench/compare/profile_perf.py",
            "fib_recursive.perf.json",
        )
        for marker in required:
            with self.subTest(marker=marker):
                self.assertIn(marker, workflow)

    def test_perf_expected_stdout_preserves_the_trailing_line_ending(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("printf -v EXPECTED_STDOUT", workflow)
        self.assertIn("832040" + chr(92) + "012", workflow)
        self.assertNotIn('EXPECTED_STDOUT="$(printf', workflow)
    def test_backend_changes_trigger_fresh_codegen_evidence(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        for path in (
            "src/backend/mir_qbe.zig",
            "src/core/mir.zig",
            "src/core/mir/compile.zig",
            "src/core/mir/types.zig",
            "src/commands/qbe_cmd.zig",
        ):
            with self.subTest(path=path):
                self.assertIn(path, workflow)

    def test_codegen_capture_precedes_metadata_and_artifact_upload(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        capture = workflow.index("name: Capture QBE codegen evidence")
        host = workflow.index("name: Capture host metadata")
        upload = workflow.index("name: Upload raw campaign")
        self.assertLess(capture, host)
        self.assertLess(host, upload)

    def test_static_ci_runs_this_contract(self):
        ci = CI.read_text(encoding="utf-8")
        self.assertIn("Benchmark codegen evidence contract", ci)
        self.assertIn(
            "python3 -m unittest discover -s tests -p 'test_benchmark_codegen_contract.py' -v",
            ci,
        )


if __name__ == "__main__":
    unittest.main()
832040\n'", workflow)
        self.assertNotIn('EXPECTED_STDOUT="$(printf', workflow)

    def test_backend_changes_trigger_fresh_codegen_evidence(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        for path in (
            "src/backend/mir_qbe.zig",
            "src/core/mir.zig",
            "src/core/mir/compile.zig",
            "src/core/mir/types.zig",
            "src/commands/qbe_cmd.zig",
        ):
            with self.subTest(path=path):
                self.assertIn(path, workflow)

    def test_codegen_capture_precedes_metadata_and_artifact_upload(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        capture = workflow.index("name: Capture QBE codegen evidence")
        host = workflow.index("name: Capture host metadata")
        upload = workflow.index("name: Upload raw campaign")
        self.assertLess(capture, host)
        self.assertLess(host, upload)

    def test_static_ci_runs_this_contract(self):
        ci = CI.read_text(encoding="utf-8")
        self.assertIn("Benchmark codegen evidence contract", ci)
        self.assertIn(
            "python3 -m unittest discover -s tests -p 'test_benchmark_codegen_contract.py' -v",
            ci,
        )


if __name__ == "__main__":
    unittest.main()
