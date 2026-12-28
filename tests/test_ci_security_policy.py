import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "check_ci_security.py"
SPEC = importlib.util.spec_from_file_location("check_ci_security", SCRIPT)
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


if __name__ == "__main__":
    unittest.main()
