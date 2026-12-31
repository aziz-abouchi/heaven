#!/usr/bin/env python3
"""Tests for the live-registry capability manifest adapter."""
import importlib.util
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


def initialize():
    return {
        "jsonrpc": "2.0",
        "id": 1,
        "result": {
            "protocolVersion": "2024-11-05",
            "serverInfo": {"name": "heaven-mcp", "version": "0.1.0"},
        },
    }


def listing(tools):
    return {"jsonrpc": "2.0", "id": 2, "result": {"tools": tools}}


class ManifestTests(unittest.TestCase):
    def test_manifest_is_derived_and_counts_lifecycle(self):
        manifest = MODULE.manifest_from_responses(initialize(), listing([
            tool("stable_tool"),
            tool("experimental_tool", lifecycle="experimental"),
            tool("proof_tool", validated=True),
        ]))
        self.assertEqual(manifest["summary"]["toolCount"], 3)
        self.assertEqual(manifest["summary"]["lifecycleCounts"],
                         {"experimental": 1, "stable": 2})
        self.assertEqual(manifest["server"]["name"], "heaven-mcp")
        self.assertEqual(manifest["server"]["protocolVersion"], "2024-11-05")
        self.assertEqual([x["name"] for x in manifest["tools"]],
                         ["stable_tool", "experimental_tool", "proof_tool"])
        self.assertTrue(manifest["tools"][2]["_meta"]
                        ["io.heaven/tool-lifecycle"]["validated"])

    def test_disabled_tool_is_rejected_if_advertised(self):
        with self.assertRaisesRegex(ValueError, "disabled tool"):
            MODULE.manifest_from_responses(initialize(), listing([
                tool("disabled_tool", lifecycle="disabled", dispatchable=False)
            ]))

    def test_non_dispatchable_tool_is_rejected_if_advertised(self):
        with self.assertRaisesRegex(ValueError, "non-dispatchable"):
            MODULE.manifest_from_responses(initialize(), listing([
                tool("closed_tool", dispatchable=False)
            ]))

    def test_duplicate_names_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "duplicate tool"):
            MODULE.manifest_from_responses(initialize(), listing([
                tool("same"), tool("same")
            ]))

    def test_missing_schema_is_rejected(self):
        bad = tool("bad")
        del bad["inputSchema"]
        with self.assertRaisesRegex(ValueError, "inputSchema"):
            MODULE.manifest_from_responses(initialize(), listing([bad]))

    def test_wrong_protocol_is_rejected(self):
        bad = initialize()
        bad["jsonrpc"] = "1.0"
        with self.assertRaisesRegex(ValueError, "JSON-RPC 2.0"):
            MODULE.manifest_from_responses(bad, listing([]))

    def test_wrong_response_id_is_rejected(self):
        bad = initialize()
        bad["id"] = 9
        with self.assertRaisesRegex(ValueError, "id does not match"):
            MODULE.manifest_from_responses(bad, listing([]))

    def test_initialize_server_info_is_required(self):
        bad = initialize()
        del bad["result"]["serverInfo"]
        with self.assertRaisesRegex(ValueError, "serverInfo"):
            MODULE.manifest_from_responses(bad, listing([]))

    def test_cli_performs_mcp_handshake_before_tools_list(self):
        with tempfile.TemporaryDirectory() as tmp:
            executable = Path(tmp) / "fake-heaven"
            executable.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "requests = [json.loads(line) for line in sys.stdin if line.strip()]\n"
                "assert requests[0]['method'] == 'initialize'\n"
                "assert requests[1]['method'] == 'notifications/initialized'\n"
                "assert requests[2]['method'] == 'tools/list'\n"
                "print(json.dumps(" + repr(initialize()) + "))\n"
                "print(json.dumps(" + repr(listing([tool('live_tool')])) + "))\n",
                encoding="utf-8",
            )
            executable.chmod(0o755)
            manifest = MODULE.collect_manifest(str(executable))
            self.assertEqual(manifest["tools"][0]["name"], "live_tool")


if __name__ == "__main__":
    unittest.main()
