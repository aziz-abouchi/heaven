import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest


REPO_ROOT = Path(__file__).resolve().parents[1]
BUILD_TARGETS = REPO_ROOT / "scripts" / "build_targets.sh"


FAKE_ZIG = r"""#!/usr/bin/env python3
import fcntl
import json
import os
from pathlib import Path
import sys
import time

args = sys.argv[1:]
log = Path(os.environ["ZIG_TEST_LOG"])
state = Path(os.environ["ZIG_TEST_STATE"])

with state.open("a+", encoding="utf-8") as handle:
    fcntl.flock(handle, fcntl.LOCK_EX)
    handle.seek(0)
    active, maximum = [int(x or 0) for x in (handle.readline().strip(), handle.readline().strip())]
    active += 1
    maximum = max(maximum, active)
    handle.seek(0)
    handle.truncate()
    handle.write(f"{active}\n{maximum}\n")
    handle.flush()
    fcntl.flock(handle, fcntl.LOCK_UN)

try:
    with log.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(args) + "\n")
    is_test = "test" in args
    is_wasm = "-Dtarget=wasm32-freestanding" in args
    if not is_test:
        time.sleep(0.35)
    if is_wasm:
        prefix = Path(args[args.index("--prefix") + 1])
        output = prefix / "bin" / "heaven-freestanding.wasm"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(b"wasm-test-artifact")
finally:
    with state.open("a+", encoding="utf-8") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        handle.seek(0)
        active, maximum = [int(x or 0) for x in (handle.readline().strip(), handle.readline().strip())]
        active -= 1
        handle.seek(0)
        handle.truncate()
        handle.write(f"{active}\n{maximum}\n")
        handle.flush()
        fcntl.flock(handle, fcntl.LOCK_UN)
"""


class BuildTargetsTests(unittest.TestCase):
    def run_helper(self, parallel_mode):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        bindir = root / "bin"
        bindir.mkdir()
        zig = bindir / "zig"
        zig.write_text(FAKE_ZIG, encoding="utf-8")
        zig.chmod(0o755)

        (root / "src" / "vessel" / "public").mkdir(parents=True)
        log = root / "zig-calls.jsonl"
        state = root / "parallel-state.txt"
        state.write_text("0\n0\n", encoding="utf-8")

        env = os.environ.copy()
        env.update({
            "PATH": f"{bindir}{os.pathsep}{env.get('PATH', '')}",
            "HEAVEN_PARALLEL_BUILDS": parallel_mode,
            "HEAVEN_NO_WASM": "0",
            "ZIG_TEST_LOG": str(log),
            "ZIG_TEST_STATE": str(state),
        })
        result = subprocess.run(
            ["bash", str(BUILD_TARGETS), str(root)],
            cwd=REPO_ROOT,
            env=env,
            text=True,
            capture_output=True,
            check=False,
            timeout=20,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]
        active, maximum = [int(x) for x in state.read_text(encoding="utf-8").splitlines()]
        return root, calls, active, maximum

    def test_parallel_builds_use_isolated_caches_and_publish_wasm(self):
        root, calls, active, maximum = self.run_helper("1")
        self.assertEqual(active, 0)
        self.assertGreaterEqual(maximum, 2)

        build_calls = [args for args in calls if "build" in args and "test" not in args]
        test_calls = [args for args in calls if "test" in args]
        self.assertEqual(len(build_calls), 2)
        self.assertEqual(len(test_calls), 1)

        cache_dirs = {args[args.index("--cache-dir") + 1] for args in build_calls}
        global_dirs = {args[args.index("--global-cache-dir") + 1] for args in build_calls}
        prefixes = {args[args.index("--prefix") + 1] for args in build_calls}
        self.assertEqual(len(cache_dirs), 2)
        self.assertEqual(len(global_dirs), 2)
        self.assertEqual(len(prefixes), 2)

        wasm_public = root / "src" / "vessel" / "public" / "heaven.wasm"
        wasm_site = root / "site" / "repl" / "heaven.wasm"
        self.assertEqual(wasm_public.read_bytes(), b"wasm-test-artifact")
        self.assertEqual(wasm_site.read_bytes(), b"wasm-test-artifact")

        test_args = test_calls[0]
        self.assertEqual(
            test_args[test_args.index("--cache-dir") + 1],
            str(root / ".zig-cache" / "native-build"),
        )

    def test_explicit_sequential_mode_does_not_overlap_builds(self):
        _, _, active, maximum = self.run_helper("0")
        self.assertEqual(active, 0)
        self.assertEqual(maximum, 1)


if __name__ == "__main__":
    unittest.main()
