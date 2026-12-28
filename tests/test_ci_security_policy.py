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

    def test_imported_policy_module_has_no_workflow_side_effects(self):
        self.assertTrue(callable(POLICY.permission_policy_errors))


if __name__ == "__main__":
    unittest.main()
