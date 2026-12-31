import importlib.util
from pathlib import Path
import unittest

POLICY_PATH = Path(__file__).resolve().parents[1] / "scripts" / "ci_permission_policy.py"
SPEC = importlib.util.spec_from_file_location("ci_permission_policy", POLICY_PATH)
POLICY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(POLICY)


class PermissionPolicyTests(unittest.TestCase):
    def test_rejects_job_level_contents_write(self):
        workflow = """permissions:
  contents: read
jobs:
  build:
    permissions:
      contents: write
"""
        errors = POLICY.permission_policy_errors("ci.yml", workflow)
        self.assertTrue(any("contents: write" in error for error in errors))

    def test_allows_only_scoped_pages_deploy_writes(self):
        workflow = """permissions:
  contents: read
jobs:
  build:
    permissions:
      contents: read
  deploy:
    needs: build
    permissions:
      pages: write
      id-token: write
"""
        self.assertEqual([], POLICY.permission_policy_errors("deploy.yml", workflow))

    def test_rejects_write_all(self):
        workflow = """permissions: write-all
jobs:
  build:
    runs-on: ubuntu-24.04
"""
        self.assertTrue(POLICY.permission_policy_errors("ci.yml", workflow))

    def test_rejects_pages_write_outside_deploy_job(self):
        workflow = """permissions:
  contents: read
jobs:
  publish:
    permissions:
      pages: write
"""
        self.assertTrue(POLICY.permission_policy_errors("deploy.yml", workflow))

    def test_rejects_write_all_even_for_allowed_deploy_scopes(self):
        for scope in ("pages", "id-token"):
            with self.subTest(scope=scope):
                workflow = f"""permissions:
  contents: read
jobs:
  deploy:
    needs: build
    permissions:
      {scope}: write-all
"""
                errors = POLICY.permission_policy_errors("deploy.yml", workflow)
                self.assertTrue(any("write-all" in error for error in errors))

    def test_rejects_nested_or_malformed_permission_entries(self):
        fixtures = (
            """permissions:
  contents: read
  packages:
    write
jobs:
  build:
    permissions:
      contents: read
""",
            """permissions:
  contents
jobs:
  build:
    permissions:
      contents: read
""",
        )
        for workflow in fixtures:
            with self.subTest(workflow=workflow):
                errors = POLICY.permission_policy_errors("ci.yml", workflow)
                self.assertTrue(any("<unsupported>" in error for error in errors))

    def test_rejects_duplicate_workflow_permissions_blocks(self):
        workflow = """permissions:
  contents: read
permissions:
  contents: none
jobs:
  build:
    runs-on: ubuntu-24.04
"""
        errors = POLICY.permission_policy_errors("ci.yml", workflow)
        self.assertTrue(any(
            "duplicate permissions block: workflow" in error
            for error in errors
        ))

    def test_rejects_duplicate_permission_scopes(self):
        workflow = """permissions:
  contents: read
jobs:
  deploy:
    permissions:
      pages: write
      pages: read
      id-token: write
"""
        errors = POLICY.permission_policy_errors("deploy.yml", workflow)
        self.assertTrue(any(
            "duplicate permission scope: pages" in error
            for error in errors
        ))

    def test_rejects_empty_permissions_block(self):
        workflow = """permissions:
jobs:
  build:
    runs-on: ubuntu-24.04
"""
        self.assertTrue(any(
            "empty or unsupported" in error
            for error in POLICY.permission_policy_errors("ci.yml", workflow)
        ))

    def test_rejects_read_all_as_a_scoped_permission_value(self):
        workflow = """permissions:
  contents: read-all
jobs:
  build:
    permissions:
      contents: read
"""
        self.assertTrue(any(
            "unsupported permission value contents: read-all" in error
            for error in POLICY.permission_policy_errors("ci.yml", workflow)
        ))

    def test_rejects_unapproved_action_occurrence_even_when_approved_sha_exists_elsewhere(self):
        approved = {"actions/checkout": {"a" * 40}}
        source = """steps:
  - uses: actions/checkout@aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  - uses: actions/checkout@bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
"""
        errors = POLICY.action_reference_errors("workflow.yml", source, approved)
        self.assertEqual(1, len(errors))
        self.assertIn("workflow.yml:3", errors[0])
        self.assertIn("unapproved action revision", errors[0])

    def test_allows_only_explicitly_approved_revisions_per_action(self):
        approved = {
            "actions/checkout": {"a" * 40, "b" * 40},
            "actions/upload-artifact": {"c" * 40},
        }
        source = """steps:
  - uses: actions/checkout@aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  - uses: actions/checkout@bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  - uses: actions/upload-artifact@cccccccccccccccccccccccccccccccccccccccc
"""
        self.assertEqual([], POLICY.action_reference_errors("workflow.yml", source, approved))

    def test_local_action_is_allowed_but_dynamic_reference_is_rejected(self):
        approved = {}
        source = """steps:
  - uses: ./tools/local-action
  - uses: actions/checkout@\u0024{{ inputs.checkout_ref }}
"""
        errors = POLICY.action_reference_errors("workflow.yml", source, approved)
        self.assertEqual(1, len(errors))
        self.assertIn("mutable or malformed", errors[0])

    def test_docker_action_requires_digest(self):
        approved = {}
        source = """steps:
  - uses: docker://ghcr.io/example/action:latest
  - uses: docker://ghcr.io/example/action@sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
"""
        errors = POLICY.action_reference_errors("workflow.yml", source, approved)
        self.assertEqual(1, len(errors))
        self.assertIn("Docker action must be pinned", errors[0])

    def test_rejects_unreviewed_external_action(self):
        source = """steps:
  - uses: third-party/action@aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
"""
        errors = POLICY.action_reference_errors("workflow.yml", source, {})
        self.assertEqual(1, len(errors))
        self.assertIn("not in the reviewed allowlist", errors[0])

    def test_imported_policy_module_has_no_workflow_side_effects(self):
        self.assertTrue(callable(POLICY.permission_policy_errors))

    def test_book_only_pages_deploy_does_not_require_zig(self):
        workflow = """name: Deploy Heaven Books
jobs:
  build:
    steps:
      - run: mdbook build docs/book
  deploy:
    needs: build
"""
        self.assertFalse(POLICY.requires_zig_toolchain_verification(workflow))

    def test_wasm_deploy_requires_zig_archive_verification(self):
        workflow = """jobs:
  build:
    steps:
      - name: Build WASM
        run: zig build -Dtarget=wasm32-freestanding
"""
        self.assertTrue(POLICY.requires_zig_toolchain_verification(workflow))


if __name__ == "__main__":
    unittest.main()
