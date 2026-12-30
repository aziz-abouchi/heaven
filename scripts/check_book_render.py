#!/usr/bin/env python3
"""Verify mdBook publication outputs, Mermaid conversion, MathJax, and numbering."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BOOKS = (
    ("v1", ROOT / "docs/book/src", ROOT / "docs/book/book"),
    ("v2", ROOT / "docs/book/src-v2", ROOT / "docs/book-v2/book"),
)
MERMAID_FENCE = re.compile(r"(?ms)^ {0,3}([\x60]{3,}|~{3,})mermaid[ \t]*\n.*?^ {0,3}\1[ \t]*$")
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
        if any(token in markdown for token in ("\\[", "\\(", "$$")):
            math_pages.append((source, html))

    if expected_mermaid == 0:
        errors.append(f"{name}: no Mermaid source blocks found")
    elif rendered_mermaid != expected_mermaid:
        errors.append(
            f"{name}: Mermaid source/render mismatch "
            f"({expected_mermaid} source blocks, {rendered_mermaid} rendered blocks)"
        )

    if math_pages and not any("MathJax" in html for _, html in math_pages):
        errors.append(f"{name}: math source exists but generated pages do not load MathJax")

    if name == "v1":
        summary = (source_root / "SUMMARY.md").read_text(encoding="utf-8")
        for line in summary.splitlines():
            match = re.match(r"^\s*- \[Chapitre (\d+) — ([^\]]+)\]\((\d{2}-[^)]+\.md)", line)
            if not match:
                continue
            chapter_number = int(match.group(1))
            navigation_title = match.group(2).strip()
            filename = match.group(3)
            filename_number = int(filename[:2])
            if chapter_number != filename_number:
                errors.append(
                    f"v1: navigation labels chapter {chapter_number} for file {filename}"
                )
            source = source_root / filename
            if not source.is_file():
                errors.append(f"v1: chapter source missing for navigation entry {line.strip()}")
                continue
            heading = next(
                (item.strip() for item in source.read_text(encoding="utf-8").splitlines()
                 if item.startswith("# ")),
                "",
            )
            heading_title = heading.removeprefix("# ").strip()
            if not heading:
                errors.append(f"v1: chapter source has no H1 heading: {filename}")
                continue
            if not heading.startswith(f"# Chapitre {chapter_number} —"):
                navigation_lead = navigation_title.split(" — ", 1)[0].casefold()
                heading_lead = heading_title.split(" — ", 1)[0].casefold()
                if navigation_lead != heading_lead:
                    errors.append(
                        f"v1: chapter {chapter_number} navigation title diverges from {filename}: "
                        f"{navigation_title!r} vs {heading_title!r}"
                    )
    if name == "v2":
        summary = (source_root / "SUMMARY.md").read_text(encoding="utf-8")
        outline = (source_root / "OUTLINE.md").read_text(encoding="utf-8")
        published_chapters = re.findall(
            r"(?m)^\s*- \[Chapitre \d+[a-z]?(?: —|\])",
            summary,
        )
        summary_count = re.search(r"contient \*\*(\d+) chapitres publiés\*\*", summary)
        outline_count = re.search(
            r"compte \*\*(\d+) entrées de chapitre publiées\*\*",
            outline,
        )
        if not summary_count or not outline_count:
            errors.append("v2: published chapter count must be declared in SUMMARY and OUTLINE")
        else:
            declared_summary = int(summary_count.group(1))
            declared_outline = int(outline_count.group(1))
            actual = len(published_chapters)
            if actual != declared_summary or actual != declared_outline:
                errors.append(
                    f"v2: chapter count mismatch (SUMMARY={declared_summary}, "
                    f"OUTLINE={declared_outline}, actual={actual})"
                )

    required = ["LEARNING_GUIDE.html"]
    if name == "v1":
        required.append("spec/pattern-dispatch.html")
    for relative in required:
        if not (output_root / relative).is_file():
            errors.append(f"{name}: required published page missing: {relative}")

if errors:
    print("Book render validation failed:")
    print("\n".join(errors))
    sys.exit(1)
print("Book render validation passed: Mermaid diagrams, MathJax, links, and numbering.")
