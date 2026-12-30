#!/usr/bin/env python3
"""Verify mdBook publication outputs, Mermaid conversion, and MathJax setup."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BOOKS = (
    ("v1", ROOT / "docs/book/src", ROOT / "docs/book/book"),
    ("v2", ROOT / "docs/book/src-v2", ROOT / "docs/book-v2/book"),
)
MERMAID_FENCE = re.compile(r"(?ms)^ {0,3}(`{3,}|~{3,})mermaid[ \t]*\n.*?^ {0,3}\1[ \t]*$")
MATH = re.compile(r"\\\\\[|\\\\\(|\\\\\]|\\\\\)|\\$\\$")

errors = []
for name, source_root, output_root in BOOKS:
    if not source_root.is_dir() or not output_root.is_dir():
        errors.append(f"{name}: source or generated output directory is missing")
        continue

    expected_mermaid = 0
    rendered_mermaid = 0
    math_pages = []
    for source in source_root.rglob("*.md"):
        relative = source.relative_to(source_root)
        if relative.name == "SUMMARY.md":
            continue
        output_relative = relative.with_suffix(".html")
        if relative.name.lower() == "readme.md":
            output_relative = relative.with_name("index.html")
        output = output_root / output_relative
        if not output.is_file():
            continue
        markdown = source.read_text(encoding="utf-8")
        html = output.read_text(encoding="utf-8")
        expected_mermaid += len(MERMAID_FENCE.findall(markdown))
        rendered_mermaid += html.count('<pre class="mermaid">')
        if MATH.search(markdown):
            math_pages.append((source, html))

    if expected_mermaid == 0:
        errors.append(f"{name}: no Mermaid source blocks found; check the source inventory")
    elif rendered_mermaid != expected_mermaid:
        errors.append(
            f"{name}: Mermaid source/render mismatch "
            f"({expected_mermaid} source blocks, {rendered_mermaid} rendered blocks)"
        )

    if math_pages and not any("MathJax" in html for _, html in math_pages):
        errors.append(f"{name}: math source exists but generated pages do not load MathJax")

    required = ["LEARNING_GUIDE.html"]
    if name == "v1":
        required.append("spec/pattern-dispatch.html")
    for relative in required:
        if not (output_root / relative).is_file():
            errors.append(f"{name}: required published page missing: {relative}")

if errors:
    print("Book render validation failed:")
    print("\\n".join(errors))
    sys.exit(1)
print("Book render validation passed: Mermaid diagrams, MathJax, and required pages are present.")
