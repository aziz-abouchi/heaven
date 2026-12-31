#!/usr/bin/env python3
"""Deterministic, network-independent inventory of tracked Zig dependencies."""
from __future__ import annotations
import argparse
from bisect import bisect_right
import json
import posixpath
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

IMPORT_RE = re.compile(r'@import\s*\(\s*"([^"]+)"\s*\)', re.S)
MODULE_DECL_RE = re.compile(r"const\s+(\w+)\s*=\s*b\.(addModule|createModule)\((.*?)\);", re.S)
ROOT_SOURCE_RE = re.compile(r'\.root_source_file\s*=\s*b\.path\(\s*"([^"]+)"\s*\)')
DYNAMIC_ROOT_SOURCE_RE = re.compile(r"\.root_source_file\s*=\s*b\.path\(\s*(\w+)\s*\)")
FMT_PATH_RE = re.compile(r'const\s+(\w+)\s*=\s*b\.fmt\(\s*"([^"]+)"')
MODULE_ADD_OPTIONS_RE = re.compile(r'\w+\.addOptions\(\s*"([^"]+)"\s*,\s*(\w+)\s*\)')
MODULE_ADD_IMPORT_RE = re.compile(r'\w+\.addImport\(\s*"([^"]+)"\s*,\s*(\w+)\s*\)')
MODULE_STRUCT_IMPORT_RE = re.compile(r'\.name\s*=\s*"([^"]+)"\s*,\s*\.module\s*=\s*(\w+)')
OPTIONS_DECL_RE = re.compile(r"const\s+(\w+)\s*=\s*b\.addOptions\(")
REFERENCE_PATTERNS = (
    ("zig_command", re.compile(r"(?<![\w.-])(?:[^\s\"'=]+/)?zig(?:\.exe)?\s+(?:build|test|run|build-exe|build-lib|fmt|env|version)\b")),
    ("zig_setup", re.compile(r"(?:setup-zig|ZIG_VERSION|ZIG_SHA256|ziglang/zig)")),
    ("zig_variable_command", re.compile(r"(?:\$\{?ZIG\}?|%ZIG%)\s+(?:build|test|run|build-exe|build-lib|fmt|env|version)\b")),
    ("zig_env_assignment", re.compile(r"\bZIG\s*=\s*(?:zig|[^\s]+/zig)(?:\.exe)?\b")),
    ("tree_sitter_zig_grammar", re.compile(r"tree[-_]sitter[-_]zig")),
    ("zig_build_file", re.compile(r"(?<![\w.-])build\.zig(?:\.zon)?")),
    ("zig_cache_or_output", re.compile(r"(?:\.zig-cache|zig-out|zig-cache)")),
    ("zig_source_path", re.compile(r"(?<![\w./-])[\w./-]+\.zig\b")),
)

def classify_source(path: str) -> str:
    name = posixpath.basename(path)
    if ".pre-" in name or ".bak" in name or "backup" in path.lower():
        return "historical_backup"
    if path in ("build.zig", "build.zig.zon"):
        return "bootstrap_build"
    if path.startswith("bench/"):
        return "benchmark_fixture"
    if path.startswith("src/vessel/"):
        return "legacy_vessel_subsystem"
    if path.startswith("vendor/"):
        return "vendored_dependency"
    if path.startswith("tests/") or name.startswith("test_") or name.endswith("_test.zig"):
        return "test"
    if path.startswith("scripts/"):
        return "build_tooling"
    if path.startswith("src/platform/"):
        return "host_adapter"
    if path.startswith("src/"):
        return "semantic_compiler_runtime"
    return "other_zig"

def classify_reference(path: str) -> str:
    if "tree-sitter-zig" in path or "tree_sitter_zig" in path:
        return "syntax_tooling_not_compiler"
    if path.startswith("docs/") or path.lower().endswith((".md", ".rst", ".txt")):
        return "historical_or_normative_documentation"
    if path.startswith(".github/workflows/"):
        return "ci_bootstrap"
    if path.startswith("scripts/") or path in ("build.sh", "Makefile"):
        return "build_tooling"
    if path.startswith("src/"):
        return "runtime_or_compiler_reference"
    return "other_reference"

def build_module_aliases(files: dict[str, str]) -> tuple[dict[str, str], set[str]]:
    aliases: dict[str, str] = {}
    variables: dict[str, str] = {}
    options: set[str] = set()
    dynamic_paths: dict[str, str] = {}
    for path, content in files.items():
        if posixpath.basename(path) != "build.zig":
            continue
        # Preserve the format expression itself. A dynamic b.fmt path is
        # evidence of an injected module, but cannot be resolved to one source
        # file without evaluating build.zig.
        dynamic_paths.update({name: template for name, template in FMT_PATH_RE.findall(content)})
        for match in MODULE_DECL_RE.finditer(content):
            variable, declaration_kind, body = match.groups()
            root = ROOT_SOURCE_RE.search(body)
            dynamic_root = DYNAMIC_ROOT_SOURCE_RE.search(body)
            if root:
                source_path = root.group(1)
            elif dynamic_root and dynamic_root.group(1) in dynamic_paths:
                source_path = "dynamic:" + dynamic_paths[dynamic_root.group(1)]
            else:
                continue
            variables[variable] = source_path
            if declaration_kind == "addModule":
                name = re.match(r'\s*"([^"]+)"', body)
                if name:
                    aliases[name.group(1)] = source_path
            elif variable.endswith("_mod"):
                aliases.setdefault(variable[:-4], source_path)
        for match in MODULE_ADD_IMPORT_RE.finditer(content):
            name, variable = match.groups()
            if variable in variables:
                aliases[name] = variables[variable]
        for match in MODULE_STRUCT_IMPORT_RE.finditer(content):
            name, variable = match.groups()
            if variable in variables:
                aliases[name] = variables[variable]
        declared_options = set(OPTIONS_DECL_RE.findall(content))
        options.update(declared_options)
        options.update(name for name, variable in MODULE_ADD_OPTIONS_RE.findall(content) if variable in declared_options)
    return dict(sorted(aliases.items())), options

def resolve_import(source: str, module: str, tracked: set[str], aliases: dict[str, str], options: set[str]) -> tuple[str, str | None]:
    if module in ("std", "builtin"):
        return "zig_standard_library", None
    if module.startswith("@"):
        return "external_module", None
    if module in aliases:
        target = aliases[module]
        return ("build_injected_dynamic_module" if target.startswith("dynamic:") else "build_injected_module"), target
    if module in options:
        return "build_generated_options", None
    relative = posixpath.normpath(posixpath.join(posixpath.dirname(source), module))
    candidates = [relative if relative.endswith(".zig") else relative + ".zig"]
    root_candidate = module if module.endswith(".zig") else module + ".zig"
    candidates.append(root_candidate)
    for candidate in candidates:
        if candidate in tracked:
            return "tracked_source", candidate
    return "build_injected_or_unresolved_module", None

RESPONSIBILITY_HINTS = {
    "bootstrap_build": "bootstrap/build",
    "benchmark_fixture": "benchmark",
    "legacy_vessel_subsystem": "legacy subsystem",
    "vendored_dependency": "third-party dependency",
    "test": "test infrastructure",
    "build_tooling": "build tooling",
    "host_adapter": "platform/host adapter",
    "semantic_compiler_runtime": "compiler/runtime",
    "other_zig": "unclassified Zig ownership",
    "historical_backup": "historical archive",
}

def build_dependency_graph(sources: list[dict], imports: list[dict]) -> dict:
    """Build a deterministic graph from imports resolved to tracked Zig files.

    Edges to std, generated options, external modules and dynamic templates are
    intentionally excluded: they are not concrete tracked-source dependencies.
    """
    source_by_path = {item["path"]: item for item in sources}
    paths = sorted(source_by_path)
    adjacency = {path: set() for path in paths}
    edges = []
    for item in imports:
        target = item["target"]
        if item["source"] not in source_by_path or target not in source_by_path:
            continue
        if item["kind"] not in ("tracked_source", "build_injected_module"):
            continue
        adjacency[item["source"]].add(target)
        edges.append({
            "source": item["source"],
            "target": target,
            "line": item["line"],
            "module": item["module"],
            "kind": item["kind"],
        })
    edges.sort(key=lambda item: (item["source"], item["target"], item["line"], item["module"], item["kind"]))

    index = 0
    indices: dict[str, int] = {}
    lowlinks: dict[str, int] = {}
    stack: list[str] = []
    on_stack: set[str] = set()
    components: list[list[str]] = []

    def visit(node: str) -> None:
        nonlocal index
        indices[node] = index
        lowlinks[node] = index
        index += 1
        stack.append(node)
        on_stack.add(node)
        for target in sorted(adjacency[node]):
            if target not in indices:
                visit(target)
                lowlinks[node] = min(lowlinks[node], lowlinks[target])
            elif target in on_stack:
                lowlinks[node] = min(lowlinks[node], indices[target])
        if lowlinks[node] == indices[node]:
            component = []
            while True:
                member = stack.pop()
                on_stack.remove(member)
                component.append(member)
                if member == node:
                    break
            component.sort()
            if len(component) > 1 or node in adjacency[node]:
                components.append(component)

    for path in paths:
        if path not in indices:
            visit(path)
    components.sort(key=lambda component: component[0])

    incoming = Counter(edge["target"] for edge in edges)
    outgoing = Counter(edge["source"] for edge in edges)
    nodes = []
    for path in paths:
        source = source_by_path[path]
        category = source["category"]
        nodes.append({
            "path": path,
            "category": category,
            "review_required": source["review_required"],
            "responsibility_hint": RESPONSIBILITY_HINTS.get(category, "manual classification"),
            "in_degree": incoming[path],
            "out_degree": outgoing[path],
        })
    review_queue = sorted(
        (node for node in nodes if node["review_required"]),
        key=lambda node: (
            -(node["in_degree"] + node["out_degree"]),
            node["category"],
            node["path"],
        ),
    )
    hubs = sorted(
        (node for node in nodes if node["in_degree"] + node["out_degree"] > 0),
        key=lambda node: (-(node["in_degree"] + node["out_degree"]), node["path"]),
    )
    return {
        "node_count": len(nodes),
        "edge_count": len(edges),
        "nodes": nodes,
        "edges": edges,
        "strongly_connected_components": components,
        "review_queue": review_queue,
        "highest_degree_first": hubs,
        "limits": [
            "The graph includes only import edges resolved to tracked Zig source files.",
            "Dynamic build paths, generated options, standard-library imports and external modules are excluded from concrete edges.",
            "A strongly connected component is a source-level import cycle candidate, not proof of a runtime cycle.",
            "Responsibility hints are heuristic routing suggestions, not assigned owners or migration decisions.",
        ],
    }

def build_inventory(files: dict[str, str]) -> dict:
    tracked = set(files)
    module_aliases, option_modules = build_module_aliases(files)
    sources, imports, references = [], [], []
    for path in sorted(files):
        content = files[path]
        if path.endswith(".zig"):
            category = classify_source(path)
            sources.append({"path": path, "category": category,
                            "review_required": category in ("semantic_compiler_runtime", "host_adapter", "legacy_vessel_subsystem", "vendored_dependency", "other_zig")})
            line_starts = [0]
            line_starts.extend(index + 1 for index, char in enumerate(content) if char == "\n")
            for match in IMPORT_RE.finditer(content):
                module = match.group(1)
                line_number = bisect_right(line_starts, match.start())
                kind, target = resolve_import(path, module, tracked, module_aliases, option_modules)
                imports.append({"source": path, "line": line_number, "module": module,
                                "kind": kind, "target": target})
        for line_number, line in enumerate(content.splitlines(), 1):
            found = sorted({kind for kind, pattern in REFERENCE_PATTERNS if pattern.search(line)})
            for kind in found:
                references.append({"path": path, "line": line_number, "kind": kind,
                                   "category": classify_reference(path), "excerpt": line.strip()[:240]})
    categories = Counter(item["category"] for item in sources)
    reference_categories = Counter(item["category"] for item in references)
    return {
        "schema_version": 1,
        "generator": "scripts/zig_inventory.py",
        "deterministic": True,
        "network_independent": True,
        "scope": "git-tracked UTF-8 files only",
        "zig_source_count": len(sources),
        "zig_source_categories": dict(sorted(categories.items())),
        "build_module_alias_count": len(module_aliases),
        "build_module_aliases": [{"name": name, "source": source} for name, source in module_aliases.items()],
        "build_options_modules": sorted(option_modules),
        "import_count": len(imports),
        "import_kinds": dict(sorted(Counter(item["kind"] for item in imports).items())),
        "unresolved_import_count": sum(1 for item in imports if item["kind"] == "build_injected_or_unresolved_module"),
        "reference_count": len(references),
        "reference_categories": dict(sorted(reference_categories.items())),
        "sources": sources,
        "imports": imports,
        "references": references,
        "dependency_graph": build_dependency_graph(sources, imports),
        "limitations": [
            "Path-based categories are heuristic and require human review.",
            "Import extraction uses a lexical pattern, not a Zig parser; comments and string examples may create false positives.",
            "Build module alias extraction is heuristic and may miss unusual build.zig construction patterns.",
            "Dynamic shell indirection and generated commands may require manual discovery.",
            "Non-UTF-8 and binary tracked files are skipped by the text scanner.",
            "A source/import inventory does not prove runtime linkage or Zig independence.",
            "Tree-sitter Zig grammar is syntax tooling, not the Zig compiler.",
        ],
    }

def render_markdown(data: dict) -> str:
    lines = [
        "# Z0 — Zig dependency inventory", "",
        "> Generated by scripts/zig_inventory.py. Heuristic categories are not",
        "> migration decisions. This report does not certify Zig independence.", "",
        f"- Tracked Zig source files: **{data['zig_source_count']}**",
        f"- Zig import edges: **{data['import_count']}**",
        f"- Unresolved import edges: **{data['unresolved_import_count']}**",
        f"- Non-source Zig references: **{data['reference_count']}**", "",
        "## Source categories", "", "| Category | Files |", "|---|---:|",
    ]
    for category, count in data["zig_source_categories"].items():
        lines.append(f"| {category} | {count} |")
    lines += ["", "## Build-injected module aliases", "", "Declared aliases: **" + str(data["build_module_alias_count"]) + "**", ""]
    for item in data["build_module_aliases"]:
        lines.append("- " + item["name"] + " -> " + item["source"])
    lines += ["", "## Import kinds", "", "| Kind | Edges |", "|---|---:|"]
    for category, count in data["import_kinds"].items():
        lines.append(f"| {category} | {count} |")
    graph = data["dependency_graph"]
    lines += [
        "",
        "## Resolved source dependency graph",
        "",
        f"- Tracked source nodes: **{graph['node_count']}**",
        f"- Resolved source edges: **{graph['edge_count']}**",
        f"- Import-cycle candidates (strongly connected components): **{len(graph['strongly_connected_components'])}**",
        "",
        "### Highest-degree files",
        "",
    ]
    for item in graph["highest_degree_first"][:20]:
        lines.append(
            f"- {item['path']} — in: {item['in_degree']}, out: {item['out_degree']}, "
            f"review hint: {item['responsibility_hint']}"
        )
    lines += ["", "### Import-cycle candidates", ""]
    if graph["strongly_connected_components"]:
        for component in graph["strongly_connected_components"]:
            lines.append("- " + " ↔ ".join(component))
    else:
        lines.append("- None detected among resolved tracked-source edges.")
    lines += ["", "### Prioritized manual review queue", ""]
    for item in graph["review_queue"][:40]:
        degree = item["in_degree"] + item["out_degree"]
        lines.append(
            f"- {item['path']} — {item['category']}; degree {degree}; "
            f"review hint: {item['responsibility_hint']}"
        )
    lines += ["", "Graph limits:", ""]
    lines.extend(f"- {item}" for item in graph["limits"])
    lines += ["", "## Files requiring manual ownership review", ""]
    for item in data["sources"]:
        if item["review_required"]:
            lines.append(f"- {item['path']} — {item['category']}")
    lines += ["", "## Unresolved or build-injected imports", ""]
    unresolved = [item for item in data["imports"]
                  if item["target"] is None and item["kind"] == "build_injected_or_unresolved_module"]
    if unresolved:
        for item in unresolved:
            lines.append(f"- {item['source']}:{item['line']} imports {item['module']}")
    else:
        lines.append("- None detected.")
    lines += ["", "## Limits", ""]
    lines.extend(f"- {item}" for item in data["limitations"])
    lines += ["", "Z0 remains open until every discovered dependency has an owner, a",
              "replacement target, parity evidence, and a removal gate. Do not delete",
              "Zig sources during inventory-only work.", ""]
    return "\n".join(lines)

def tracked_text_files(root: Path) -> dict[str, str]:
    result = subprocess.run(["git", "ls-files", "-z"], cwd=root, check=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    files = {}
    for raw_path in result.stdout.split(b"\0"):
        if not raw_path:
            continue
        path = raw_path.decode("utf-8")
        try:
            files[path] = (root / path).read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
    return files

def write_output(path: str | None, content: str) -> None:
    if not path:
        return
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding="utf-8", newline="\n")

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", dest="json_path", help="write JSON inventory to this path")
    parser.add_argument("--markdown", dest="markdown_path", help="write Markdown report to this path")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        data = build_inventory(tracked_text_files(root))
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"zig inventory: {error}", file=sys.stderr)
        return 2
    json_text = json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
    markdown_text = render_markdown(data)
    if args.json_path or args.markdown_path:
        write_output(args.json_path, json_text)
        write_output(args.markdown_path, markdown_text)
    else:
        sys.stdout.write(json_text)
    print(f"Z0 inventory: {data['zig_source_count']} Zig files, {data['import_count']} imports, {data['reference_count']} references", file=sys.stderr)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
