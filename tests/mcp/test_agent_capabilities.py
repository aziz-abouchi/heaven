#!/usr/bin/env python3
"""Tests for the live-registry capability manifest adapter."""
import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "agent_capabilities.py"
SPEC = importlib.util.spec_from_file_location("agent_capabilities", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(MODULE)


def tool(name, lifecycle="stable", dispatchable=True, validated=False):
    return {
        "name": name,
        "description": "test tool",
        "inputSchema": {"type": "object", "properties": {}},
        "_meta": {
            "io.heaven/tool-lifecycle": {
                "lifecycle": lifecycle,
                "dispatchable": dispatchable,
                "validated": validated,
            }
        },
    }


class ManifestTests(unittest.TestCase):
    def response(self, tools):
        return {"jsonrpc": "2.0", "id": 1, "result": {"tools": tools}}

    def test_manifest_is_derived_and_counts_lifecycle(self):
        manifest = MODULE.manifest_from_response(self.response([
            tool("stable_tool"),
            tool("experimental_tool", lifecycle="experimental"),
            tool("proof_tool", validated=True),
        ]))
        self.assertEqual(manifest["summary"]["toolCount"], 3)
        self.assertEqual(manifest["summary"]["lifecycleCounts"],
                         {"experimental": 1, "stable": 2})
        self.assertEqual([x["name"] for x in manifest["tools"]],
                         ["stable_tool", "experimental_tool", "proof_tool"])
        self.assertTrue(manifest["tools"][2]["_meta"]
                        ["io.heaven/tool-lifecycle"]["validated"])

    def test_disabled_tool_is_rejected_if_advertised(self):
        with self.assertRaisesRegex(ValueError, "disabled tool"):
            MODULE.manifest_from_response(self.response([
                tool("disabled_tool", lifecycle="disabled", dispatchable=False)
            ]))

    def test_non_dispatchable_tool_is_rejected_if_advertised(self):
        with self.assertRaisesRegex(ValueError, "non-dispatchable"):
            MODULE.manifest_from_response(self.response([
                tool("closed_tool", dispatchable=False)
            ]))

    def test_duplicate_names_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "duplicate tool"):
            MODULE.manifest_from_response(self.response([tool("same"), tool("same")]))

    def test_missing_schema_is_rejected(self):
        bad = tool("bad")
        del bad["inputSchema"]
        with self.assertRaisesRegex(ValueError, "inputSchema"):
            MODULE.manifest_from_response(self.response([bad]))

    def test_wrong_protocol_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "JSON-RPC 2.0"):
            MODULE.manifest_from_response({"jsonrpc": "1.0", "result": {"tools": []}})

    def test_cli_queries_live_mcp_server(self):
        with tempfile.TemporaryDirectory() as tmp:
            executable = Path(tmp) / "fake-heaven"
            executable.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "request = json.loads(sys.stdin.readline())\n"
                "assert request['method'] == 'tools/list'\n"
                "print(json.dumps(" + repr(self.response([tool("live_tool")])) + "))\n",
                encoding="utf-8",
            )
            executable.chmod(0o755)
            manifest = MODULE.collect_manifest(str(executable))
            self.assertEqual(manifest["tools"][0]["name"], "live_tool")


if __name__ == "__main__":
    unittest.main()
