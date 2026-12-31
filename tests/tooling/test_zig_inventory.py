import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "zig_inventory.py"
SPEC = importlib.util.spec_from_file_location("zig_inventory", SCRIPT)
INVENTORY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(INVENTORY)


class ZigInventoryTests(unittest.TestCase):
    def test_tracks_every_zig_source_and_classifies_by_role(self):
        files = {
            "build.zig": 'const std = @import("std");\n',
            "src/core/mir.zig": 'const std = @import("std");\nconst parser = @import("../parse.zig");\n',
            "src/parse.zig": 'const builtin = @import("builtin");\n',
            "src/platform/tls.zig": 'const std = @import("std");\n',
            "tests/unit_test.zig": 'const std = @import("std");\n',
            "bench/fixture.zig": "pub fn main() void {}\n",
            "src/main.pre-loader.zig": "historical\n",
            "src/vessel/bridge.zig": "legacy bridge\n",
            "vendor/tree-sitter-heaven/bindings/zig/root.zig": "vendored binding\n",
        }
        data = INVENTORY.build_inventory(files)
        self.assertEqual(9, data["zig_source_count"])
        categories = data["zig_source_categories"]
        self.assertEqual(1, categories["bootstrap_build"])
        self.assertEqual(2, categories["semantic_compiler_runtime"])
        self.assertEqual(1, categories["host_adapter"])
        self.assertEqual(1, categories["test"])
        self.assertEqual(1, categories["benchmark_fixture"])
        self.assertEqual(1, categories["historical_backup"])
        self.assertEqual(1, categories["legacy_vessel_subsystem"])
        self.assertEqual(1, categories["vendored_dependency"])
        self.assertIn(
            {"source": "src/core/mir.zig", "line": 2, "module": "../parse.zig", "kind": "tracked_source", "target": "src/parse.zig"},
            data["imports"],
        )

    def test_finds_direct_commands_ci_setup_and_build_files(self):
        files = {
            "build.sh": "zig build\n",
            ".github/workflows/ci.yml": "ZIG_VERSION: 0.15.2\nuses: mlugg/setup-zig@abc\n",
            "build-local.sh": "ZIG=/opt/zig/zig\n$ZIG build-exe src/main.zig\n",
            "vendor/tree-sitter-zig/README.md": "tree-sitter-zig grammar\n",
            "docs/guide.md": "Run zig test file.zig after editing build.zig.\n",
        }
        data = INVENTORY.build_inventory(files)
        found = {(item["path"], item["kind"], item["line"]) for item in data["references"]}
        self.assertIn(("build.sh", "zig_command", 1), found)
        self.assertIn((".github/workflows/ci.yml", "zig_setup", 1), found)
        self.assertIn(("docs/guide.md", "zig_command", 1), found)
        self.assertIn(("docs/guide.md", "zig_build_file", 1), found)
        self.assertIn(("build-local.sh", "zig_variable_command", 2), found)
        self.assertIn(("build-local.sh", "zig_env_assignment", 1), found)
        self.assertIn(("vendor/tree-sitter-zig/README.md", "tree_sitter_zig_grammar", 1), found)
        self.assertEqual("historical_or_normative_documentation", next(x for x in data["references"] if x["path"] == "docs/guide.md")["category"])
        self.assertEqual("syntax_tooling_not_compiler", next(x for x in data["references"] if x["kind"] == "tree_sitter_zig_grammar")["category"])

    def test_preserves_dynamic_build_module_path_template(self):
        files = {
            "build.zig": '''
                const generated_path = b.fmt("src/generated/{s}.zig", .{target});
                const generated_mod = b.addModule("generated", .{
                    .root_source_file = b.path(generated_path),
                });
            ''',
            "src/main.zig": 'const generated = @import("generated");\\n',
        }
        data = INVENTORY.build_inventory(files)
        self.assertIn(
            {"source": "src/main.zig", "line": 1, "module": "generated",
             "kind": "build_injected_dynamic_module",
             "target": "dynamic:src/generated/{s}.zig"},
            data["imports"],
        )

    def test_separates_standard_library_from_unresolved_build_modules(self):
        data = INVENTORY.build_inventory({
            "src/a.zig": 'const std = @import("std");\nconst options = @import("build_options");\n'
        })
        kinds = [item["kind"] for item in data["imports"]]
        self.assertEqual(["zig_standard_library", "build_injected_or_unresolved_module"], kinds)

    def test_resolves_build_injected_module_aliases(self):
        files = {
            "build.zig": '''
const expr_mod = b.addModule("expr", .{
    .root_source_file = b.path("src/expr.zig"),
});
const parse_mod = b.createModule(.{
    .root_source_file = b.path("src/parse.zig"),
});
platform_mod.addImport("parser", parse_mod);
const options = b.addOptions();
const platform_file = b.fmt("src/platform/{s}_{s}.zig", .{ arch, os });
const platform_mod = b.createModule(.{
    .root_source_file = b.path(platform_file),
});
commands_mod.addOptions("build_options", options);
''',
            "src/main.zig": '''
const Expr = @import("expr");
const Parser = @import("parser");
const Platform = @import("platform");
const options = @import("build_options");
''',
            "src/expr.zig": "",
            "src/parse.zig": "",
        }
        data = INVENTORY.build_inventory(files)
        by_name = {item["module"]: item for item in data["imports"]}
        self.assertEqual(("build_injected_module", "src/expr.zig"), (by_name["expr"]["kind"], by_name["expr"]["target"]))
        self.assertEqual(("build_injected_module", "src/parse.zig"), (by_name["parser"]["kind"], by_name["parser"]["target"]))
        self.assertEqual("build_generated_options", by_name["build_options"]["kind"])
        self.assertEqual(("build_injected_dynamic_module", "dynamic:src/platform/{s}_{s}.zig"), (by_name["platform"]["kind"], by_name["platform"]["target"]))
        self.assertEqual(0, data["unresolved_import_count"])

    def test_resolves_conditional_build_module_alias(self):
        files = {
            "build.zig": '''
const tls_mod = if (needs_stub) b.createModule(.{
    .root_source_file = b.path("src/platform/tls_stub.zig"),
}) else blk: {
    const m = b.createModule(.{
        .root_source_file = b.path("src/platform/tls.zig"),
    });
    break :blk m;
};
const platform_mod = b.createModule(.{
    .root_source_file = b.path("src/platform/platform.zig"),
    .imports = &.{ .{ .name = "tls", .module = tls_mod } },
});
''',
            "src/core/engine.zig": 'const tls = @import("tls");\\n',
        }
        data = INVENTORY.build_inventory(files)
        self.assertEqual(
            ("build_injected_conditional_module",
             "conditional:src/platform/tls_stub.zig|src/platform/tls.zig"),
            (data["imports"][0]["kind"], data["imports"][0]["target"]),
        )

    def test_resolves_build_aliases_with_zig_suffix_and_vendor_externals(self):
        files = {
            "build.zig": '''
const egraph_mod = b.createModule(.{
    .root_source_file = b.path("src/inference/eqsat/egraph.zig"),
});
''',
            "src/logic/rewrite.zig": 'const egraph = @import("egraph.zig");\\n',
            "vendor/tree-sitter-heaven/bindings/zig/test.zig": 'const ts = @import("tree-sitter");\\n',
        }
        data = INVENTORY.build_inventory(files)
        by_source = {item["source"]: item for item in data["imports"]}
        self.assertEqual(("build_injected_module_suffix_alias", "src/inference/eqsat/egraph.zig"),
                         (by_source["src/logic/rewrite.zig"]["kind"], by_source["src/logic/rewrite.zig"]["target"]))
        self.assertEqual("vendored_external_module", by_source["vendor/tree-sitter-heaven/bindings/zig/test.zig"]["kind"])
        self.assertEqual(0, data["unresolved_import_count"])

    def test_missing_zig_paths_are_reported_as_unresolved_local_imports(self):
        data = INVENTORY.build_inventory({
            "tests/test_logic.zig": 'const matrix = @import("./core/matrix.zig");\\n'
        })
        self.assertEqual("unresolved_local_import", data["imports"][0]["kind"])
        self.assertEqual("tests/core/matrix.zig", data["imports"][0]["target"])
        self.assertEqual(1, data["unresolved_import_count"])

    def test_ignores_imports_inside_line_comments(self):
        data = INVENTORY.build_inventory({
            "src/kernel/kernel.zig": """// const strategy = @import("strategy.zig");
const url = "https://example.invalid/path";
const std = @import("std");
"""
        })
        self.assertEqual(["std"], [item["module"] for item in data["imports"]])
        self.assertEqual(0, data["unresolved_import_count"])

    def test_reports_static_build_root_reachability_without_calling_files_dead(self):
        data = INVENTORY.build_inventory({
            "build.zig": 'const exe = b.addExecutable(.{ .root_source_file = b.path("src/main.zig") });\\n',
            "src/main.zig": 'const lib = @import("lib.zig");\\n',
            "src/lib.zig": 'pub const value = 1;\\n',
            "src/orphan.zig": 'pub const value = 2;\\n',
        })
        self.assertEqual(["src/main.zig"], data["build_root_sources"])
        self.assertEqual(["src/lib.zig", "src/main.zig"], data["reachable_sources"])
        self.assertEqual(["src/orphan.zig"], data["unreachable_sources"])
        report = INVENTORY.render_markdown(data)
        self.assertIn("not proof that a file is dead", report)


    def test_reachability_includes_conditional_executable_roots(self):
        files = {
            "build.zig": '''
const exe = b.addExecutable(.{
    .root_source_file = b.path(
        if (target.result.os.tag == .wasi)
            "src/vessel/wasi_main.zig"
        else if (target.query.cpu_arch == .wasm32)
            "src/vessel/wasm_entry.zig"
        else
            "src/main.zig",
    ),
});
''',
            "src/main.zig": 'const core = @import("core.zig");\n',
            "src/core.zig": "pub const value = 1;\n",
            "src/vessel/wasi_main.zig": "",
            "src/vessel/wasm_entry.zig": "",
            "src/orphan.zig": "",
        }
        data = INVENTORY.build_inventory(files)
        self.assertEqual(
            ["src/main.zig", "src/vessel/wasi_main.zig", "src/vessel/wasm_entry.zig"],
            data["build_root_sources"],
        )
        self.assertEqual(
            ["src/core.zig", "src/main.zig", "src/vessel/wasi_main.zig", "src/vessel/wasm_entry.zig"],
            data["reachable_sources"],
        )
        self.assertEqual(["src/orphan.zig"], data["unreachable_sources"])

    def test_reachability_expands_formatted_build_root_patterns(self):
        files = {
            "build.zig": '''
const platform_file = b.fmt("src/platform/{s}_{s}.zig", .{ arch, os });
const exe = b.addExecutable(.{
    .root_source_file = b.path(platform_file),
});
''',
            "src/platform/x86_linux.zig": "",
            "src/platform/wasm_wasi.zig": "",
            "src/platform/unrelated.zig": "",
        }
        data = INVENTORY.build_inventory(files)
        self.assertEqual(["src/platform/{s}_{s}.zig"], data["build_root_patterns"])
        self.assertEqual(
            ["src/platform/wasm_wasi.zig", "src/platform/x86_linux.zig"],
            data["build_root_sources"],
        )
        self.assertEqual(["src/platform/unrelated.zig"], data["unreachable_sources"])

    def test_scans_multiline_imports_and_absolute_zig_commands(self):
        files = {
            "src/multiline.zig": 'const parser = @import(\n    "parse.zig"\n);\\n',
            "src/parse.zig": "",
            "scripts/build.sh": "/opt/zig/zig build-exe src/main.zig\\n",
        }
        data = INVENTORY.build_inventory(files)
        self.assertIn(
            {"source": "src/multiline.zig", "line": 1, "module": "parse.zig",
             "kind": "tracked_source", "target": "src/parse.zig"},
            data["imports"],
        )
        self.assertIn(
            ("scripts/build.sh", "zig_command", 1),
            {(item["path"], item["kind"], item["line"]) for item in data["references"]},
        )

    def test_output_is_deterministic_for_different_mapping_orders(self):
        first = {"z.zig": "", "a.zig": ""}
        second = {"a.zig": "", "z.zig": ""}
        self.assertEqual(INVENTORY.build_inventory(first), INVENTORY.build_inventory(second))

    def test_markdown_report_states_that_inventory_is_not_independence(self):
        data = INVENTORY.build_inventory({"build.zig": 'const std = @import("std");'})
        report = INVENTORY.render_markdown(data)
        self.assertIn("does not certify Zig independence", report)
        self.assertIn("Z0 remains open", report)


if __name__ == "__main__":
    unittest.main()
