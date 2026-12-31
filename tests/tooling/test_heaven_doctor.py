from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
DOCTOR = ROOT / 'tools' / 'heaven-doctor.py'

class DoctorTests(unittest.TestCase):
    def run_doctor(self, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run([sys.executable, str(DOCTOR), *args], capture_output=True, text=True, check=False, env=env)

    def test_json_output_is_machine_readable(self) -> None:
        result = self.run_doctor('--json')
        payload = json.loads(result.stdout)
        self.assertIn('checks', payload)
        self.assertIn('zig', {item['name'] for item in payload['checks']})

    def test_missing_repository_files_are_errors(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            result = self.run_doctor('--root', directory, '--json')
            payload = json.loads(result.stdout)
            self.assertGreater(payload['errors'], 0)
            missing = [item for item in payload['checks'] if item['name'] == 'repository:build.zig']
            self.assertEqual(missing[0]['status'], 'error')

    def test_strict_mode_promotes_warnings(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative in ('build.zig', 'build.zig.zon', 'build.sh', 'src', 'core/test_suite.hvn'):
                path = root / relative
                if relative == 'src':
                    path.mkdir(parents=True, exist_ok=True)
                else:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text('', encoding='utf-8')
            bin_dir = root / 'bin'
            bin_dir.mkdir()
            zig = bin_dir / 'zig'
            zig.write_text('#!/bin/sh\necho 0.15.2\n', encoding='utf-8')
            zig.chmod(0o755)
            env = os.environ.copy()
            env['PATH'] = str(bin_dir) + os.pathsep + env.get('PATH', '')
            normal = self.run_doctor('--root', directory, '--json', env=env)
            strict = self.run_doctor('--root', directory, '--json', '--strict', env=env)
            self.assertEqual(json.loads(normal.stdout)['errors'], 0)
            self.assertEqual(next(item for item in json.loads(normal.stdout)['checks'] if item['name'] == 'repository:build.zig')['status'], 'present')
            self.assertGreater(json.loads(normal.stdout)['warnings'], 0)
            self.assertEqual(normal.returncode, 0)
            self.assertEqual(strict.returncode, 1)
if __name__ == '__main__':
    unittest.main()
