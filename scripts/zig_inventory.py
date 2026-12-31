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
from collections import Counter, defaultdict
from pathlib import Path

IMPORT_RE = re.compile(r'@import\s*\(\s*"([^"]+)"\s*\)', re.S)
MODULE_DECL_RE = re.compile(r"const\s+(\w+)\s*=\s*b\.(addModule|createModule)\((.*?)\);", re.S)
CONDITIONAL_MODULE_DECL_RE = re.compile(r"const\s+(\w+)\s*=\s*if\s*\([^)]*\)(.*?)else\s+blk:\s*\{(.*?)\};", re.S)
ROOT_SOURCE_RE = re.compile(r'\.root_source_file\s*=\s*b\.path\(\s*"([^"]+)"\s*\)')
ROOT_SOURCE_EXPR_RE = re.compile(r"\.root_source_file\s*=\s*b\.path\((.*?)\)\s*[,}]", re.S)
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
        # A conditional module can select a target-specific stub or a native
        # implementation. Record both roots without evaluating build.zig.
        for match in CONDITIONAL_MODULE_DECL_RE.finditer(content):
            variable, true_branch, false_branch = match.groups()
            roots = ROOT_SOURCE_RE.findall(true_branch + false_branch)
            if roots:
                variables[variable] = "conditional:" + "|".join(roots)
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
        if target.startswith("conditional:"):
            return "build_injected_conditional_module", target
        return ("build_injected_dynamic_module" if target.startswith("dynamic:") else "build_injected_module"), target
    if module.endswith(".zig") and module[:-4] in aliases:
        return "build_injected_module_suffix_alias", aliases[module[:-4]]
    if source.startswith("vendor/"):
        return "vendored_external_module", module
    if module in options:
        return "build_generated_options", None
    relative = posixpath.normpath(posixpath.join(posixpath.dirname(source), module))
    candidates = [relative if relative.endswith(".zig") else relative + ".zig"]
    root_candidate = module if module.endswith(".zig") else module + ".zig"
    candidates.append(root_candidate)
    for candidate in candidates:
        if candidate in tracked:
            return "tracked_source", candidate
    if module.endswith(".zig") or module.startswith(("./", "../")):
        return "unresolved_local_import", candidates[0]
    return "build_injected_or_unresolved_module", None

def strip_line_comments(content: str) -> str:
    """Blank Zig // comments while preserving strings and exact line offsets."""
    result = list(content)
    quote = None
    escaped = False
    index = 0
    while index < len(content):
        char = content[index]
        if quote is not None:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == quote:
                quote = None
        elif char in ('"', "'"):
            quote = char
        elif char == "/" and index + 1 < len(content) and content[index + 1] == "/":
            while index < len(content) and content[index] != "\n":
                result[index] = " "
                index += 1
            continue
        index += 1
    return "".join(result)


def build_reachability(files: dict[str, str], sources: list[dict], imports: list[dict]) -> tuple[list[str], list[str], list[str], list[str]]:
    """Approximate reachability from literal, conditional and formatted build roots."""
    tracked = {item["path"] for item in sources if item["path"] not in ("build.zig", "build.zig.zon")}
    root_patterns = set()
    for path, content in files.items():
        if posixpath.basename(path) != "build.zig":
            continue
        clean = strip_line_comments(content)
        dynamic_paths = {name: template for name, template in FMT_PATH_RE.findall(clean)}
        for match in ROOT_SOURCE_EXPR_RE.finditer(clean):
            expression = match.group(1)
            # Include every target-specific branch as a conservative over-approximation.
            root_patterns.update(re.findall(r'"([^"]+\.zig)"', expression))
            for variable in re.findall(r"\b[A-Za-z_]\w*\b", expression):
                if variable in dynamic_paths:
                    root_patterns.add(dynamic_paths[variable])

    roots = set()
    for template in root_patterns:
        if "{s}" in template:
            pattern = re.escape(template).replace(r"\{s\}", r"[^/]+")
            roots.update(path for path in tracked if re.fullmatch(pattern, path))
        elif template in tracked:
            roots.add(template)

    adjacency: dict[str, set[str]] = defaultdict(set)
    for item in imports:
        target = item.get("target")
        candidates = set()
        if target and target.startswith("conditional:"):
            candidates.update(target[len("conditional:"):].split("|"))
        elif target and target.startswith("dynamic:"):
            template = target[len("dynamic:"):]
            pattern = re.escape(template).replace(r"\{s\}", r"[^/]+")
            candidates.update(path for path in tracked if re.fullmatch(pattern, path))
        elif target:
            candidates.add(target)
        adjacency[item["source"]].update(candidates & tracked)

    reachable = set()
    pending = sorted(roots, reverse=True)
    while pending:
        source = pending.pop()
        if source in reachable:
            continue
        reachable.add(source)
        pending.extend(sorted(adjacency[source] - reachable, reverse=True))
    return sorted(roots), sorted(reachable), sorted(tracked - reachable), sorted(root_patterns)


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
            importable_content = strip_line_comments(content)
            for match in IMPORT_RE.finditer(importable_content):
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
    build_roots, reachable_sources, unreachable_sources, build_root_patterns = build_reachability(files, sources, imports)
    unreachable_set = set(unreachable_sources)
    unresolved_kinds = ("build_injected_or_unresolved_module", "unresolved_local_import")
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
        "unresolved_import_count": sum(1 for item in imports if item["kind"] in unresolved_kinds),
        "unresolved_imports_from_reachable_sources": sum(1 for item in imports if item["source"] in set(reachable_sources) and item["kind"] in unresolved_kinds),
        "unresolved_imports_from_unreachable_sources": sum(1 for item in imports if item["source"] in unreachable_set and item["kind"] in unresolved_kinds),
        "build_root_sources": build_roots,
        "build_root_patterns": build_root_patterns,
        "reachable_sources": reachable_sources,
        "reachable_source_count": len(reachable_sources),
        "unreachable_source_count": len(unreachable_sources),
        "unreachable_sources": unreachable_sources,
        "reference_count": len(references),
        "reference_categories": dict(sorted(reference_categories.items())),
        "sources": sources,
        "imports": imports,
        "references": references,
        "limitations": [
            "Path-based categories are heuristic and require human review.",
            "Import extraction uses a lexical pattern, not a Zig parser; line comments are stripped, but multiline string examples may still create false positives.",
            "Build reachability follows statically declared build.zig roots and imports; dynamic/generated loading may be missed.",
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
        f"- Unresolved imports from reachable sources: **{data['unresolved_imports_from_reachable_sources']}**",
        f"- Unresolved imports from unreachable sources: **{data['unresolved_imports_from_unreachable_sources']}**",
        f"- Declared build root patterns: **{len(data['build_root_patterns'])}**",
        f"- Sources reachable from declared build roots: **{data['reachable_source_count']}**",
        f"- Tracked sources not reachable from declared build roots: **{data['unreachable_source_count']}**",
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
    lines += ["", "## Files requiring manual ownership review", ""]
    for item in data["sources"]:
        if item["review_required"]:
            lines.append(f"- {item['path']} — {item['category']}")
    lines += ["", "## Sources not reachable from declared build roots", "",
              "> This is a static graph result, not proof that a file is dead or safe to delete.", ""]
    lines.extend("- " + path for path in data["unreachable_sources"])
    lines += ["", "## Unresolved or build-injected imports", ""]
    unresolved = [item for item in data["imports"]
                  if item["kind"] in ("build_injected_or_unresolved_module", "unresolved_local_import")]
    if unresolved:
        for item in unresolved:
            lines.append(f"- {item['source']}:{item['line']} imports {item['module']} ({item['kind']}; candidate: {item['target']})")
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
