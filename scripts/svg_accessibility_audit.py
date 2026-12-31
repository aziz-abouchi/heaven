#!/usr/bin/env python3
"""Build a deterministic accessibility inventory for the book SVG corpus."""
from __future__ import annotations
import argparse
import json
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

BOOK_ROOTS = ("docs/book/src/images/", "docs/book/src-v2/images/")

def inspect_svg(path: str, content: str) -> dict:
    item = {"path": path, "bytes": len(content.encode("utf-8")), "status": "needs_review",
            "role": None, "aria_labelledby": [], "title": None, "description": None,
            "missing_label_ids": [], "xml_error": None}
    try:
        root = ET.fromstring(content)
    except ET.ParseError as error:
        item.update(status="invalid_xml", xml_error=str(error))
        return item
    item["role"] = root.attrib.get("role")
    item["aria_labelledby"] = root.attrib.get("aria-labelledby", "").split()
    ids = {node.attrib["id"] for node in root.iter() if "id" in node.attrib}
    item["missing_label_ids"] = [ref for ref in item["aria_labelledby"] if ref not in ids]
    title = next((node for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "title"), None)
    desc = next((node for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "desc"), None)
    item["title"] = " ".join("".join(title.itertext()).split()) if title is not None else None
    item["description"] = " ".join("".join(desc.itertext()).split()) if desc is not None else None
    if root.attrib.get("aria-hidden", "").lower() == "true" or item["role"] in ("presentation", "none"):
        item["status"] = "decorative_explicit"
    elif item["missing_label_ids"]:
        item["status"] = "broken_label_reference"
    elif item["role"] == "img" and item["aria_labelledby"] and item["title"]:
        item["status"] = "named_image"
    elif item["role"] == "img" and root.attrib.get("aria-label", "").strip():
        item["status"] = "named_image"
    return item

def tracked_paths(root: Path) -> list[str]:
    result = subprocess.run(["git", "ls-files", "-z"], cwd=root, check=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    paths = [raw.decode("utf-8") for raw in result.stdout.split(b"\0") if raw]
    return sorted(path for path in paths if path.endswith(".svg") and path.startswith(BOOK_ROOTS))

def build_report(root: Path) -> dict:
    entries = []
    for path in tracked_paths(root):
        try:
            content = (root / path).read_text(encoding="utf-8")
            entries.append(inspect_svg(path, content))
        except (OSError, UnicodeDecodeError) as error:
            entries.append({"path": path, "status": "unreadable", "xml_error": str(error)})
    counts = Counter(entry["status"] for entry in entries)
    return {"schema_version": 1, "generator": "scripts/svg_accessibility_audit.py",
            "scope": "git-tracked SVG files under both book image directories",
            "svg_count": len(entries), "status_counts": dict(sorted(counts.items())),
            "entries": entries,
            "limitations": [
                "An accessible name does not prove that the diagram is semantically correct.",
                "A human must decide whether an SVG is informative or intentionally decorative.",
                "CI fails on malformed XML and broken aria-labelledby references; missing accessible names remain observational until human review."]}

def policy_violations(report: dict, fail_on_invalid_xml: bool = False,
                      fail_on_broken_label_references: bool = False) -> list[str]:
    violations = []
    for item in report["entries"]:
        if fail_on_invalid_xml and item["status"] in ("invalid_xml", "unreadable"):
            violations.append(f"{item['path']}: {item['status']}")
        if fail_on_broken_label_references and item["status"] == "broken_label_reference":
            violations.append(f"{item['path']}: broken_label_reference")
    return violations


def render_markdown(report: dict) -> str:
    lines = ["# Book SVG accessibility inventory", "",
             "> Generated report; this inventory does not certify semantic correctness.", "",
             f"- SVG files: **{report['svg_count']}**", "",
             "| Status | Files |", "|---|---:|"]
    lines.extend(f"| {key} | {value} |" for key, value in report["status_counts"].items())
    lines += ["", "## Files requiring review", ""]
    lines.extend(f"- {item['path']} — {item['status']}" for item in report["entries"]
                 if item["status"] not in ("named_image", "decorative_explicit"))
    lines += ["", "## Limits", ""]
    lines.extend(f"- {limit}" for limit in report["limitations"])
    return "\n".join(lines) + "\n"

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", dest="json_path")
    parser.add_argument("--markdown", dest="markdown_path")
    parser.add_argument("--fail-on-invalid-xml", action="store_true")
    parser.add_argument("--fail-on-broken-label-references", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        report = build_report(root)
        if args.json_path:
            Path(args.json_path).write_text(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        if args.markdown_path:
            Path(args.markdown_path).write_text(render_markdown(report), encoding="utf-8")
        print("SVG audit: " + ", ".join(f"{k}={v}" for k, v in report["status_counts"].items()), file=sys.stderr)
        violations = policy_violations(report, args.fail_on_invalid_xml, args.fail_on_broken_label_references)
        if violations:
            print("SVG audit policy violations: " + "; ".join(violations), file=sys.stderr)
            return 1
        return 0
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"SVG audit: {error}", file=sys.stderr)
        return 2

if __name__ == "__main__":
    raise SystemExit(main())
