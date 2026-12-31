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
    item = {
        "path": path,
        "bytes": len(content.encode("utf-8")),
        "status": "needs_review",
        "role": None,
        "aria_labelledby": [],
        "aria_describedby": [],
        "title": None,
        "title_id": None,
        "description": None,
        "description_id": None,
        "title_count": 0,
        "description_count": 0,
        "duplicate_ids": [],
        "missing_label_ids": [],
        "missing_description_ids": [],
        "xml_error": None,
    }
    try:
        root = ET.fromstring(content)
    except ET.ParseError as error:
        item.update(status="invalid_xml", xml_error=str(error))
        return item

    item["role"] = root.attrib.get("role")
    item["aria_labelledby"] = root.attrib.get("aria-labelledby", "").split()
    item["aria_describedby"] = root.attrib.get("aria-describedby", "").split()

    id_values = [node.attrib["id"] for node in root.iter() if "id" in node.attrib]
    id_counts = Counter(id_values)
    ids = set(id_values)
    item["duplicate_ids"] = sorted(identifier for identifier, count in id_counts.items() if count > 1)
    item["missing_label_ids"] = sorted(set(ref for ref in item["aria_labelledby"] if ref not in ids))
    item["missing_description_ids"] = sorted(set(ref for ref in item["aria_describedby"] if ref not in ids))

    title_nodes = [node for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "title"]
    desc_nodes = [node for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "desc"]
    item["title_count"] = len(title_nodes)
    item["description_count"] = len(desc_nodes)
    title = title_nodes[0] if title_nodes else None
    desc = desc_nodes[0] if desc_nodes else None
    item["title"] = " ".join("".join(title.itertext()).split()) if title is not None else None
    item["description"] = " ".join("".join(desc.itertext()).split()) if desc is not None else None
    item["title_id"] = title.attrib.get("id") if title is not None else None
    item["description_id"] = desc.attrib.get("id") if desc is not None else None

    labelled = set(item["aria_labelledby"])
    described = set(item["aria_describedby"])
    missing = set(item["missing_label_ids"]) | set(item["missing_description_ids"])
    has_aria_label = bool(root.attrib.get("aria-label", "").strip())
    title_referenced = bool(item["title_id"] and item["title_id"] in labelled)
    description_referenced = bool(item["description_id"] and item["description_id"] in (labelled | described))

    if root.attrib.get("aria-hidden", "").lower() == "true" or item["role"] in ("presentation", "none"):
        item["status"] = "decorative_explicit"
    elif item["duplicate_ids"] or item["title_count"] > 1 or item["description_count"] > 1:
        item["status"] = "duplicate_id_or_metadata"
    elif missing:
        item["status"] = "broken_label_reference"
    elif item["title"] and not title_referenced and not has_aria_label:
        item["status"] = "unreferenced_title"
    elif item["description"] and not description_referenced:
        item["status"] = "unreferenced_description"
    elif item["role"] == "img" and (title_referenced or has_aria_label):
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
                "A named image is not proof that its description is sufficient or that the diagram is semantically correct.",
                "This inventory is observational and does not yet fail CI for unlabeled SVGs."]}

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
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        report = build_report(root)
        if args.json_path:
            Path(args.json_path).write_text(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        if args.markdown_path:
            Path(args.markdown_path).write_text(render_markdown(report), encoding="utf-8")
        print("SVG audit: " + ", ".join(f"{k}={v}" for k, v in report["status_counts"].items()), file=sys.stderr)
        return 0
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"SVG audit: {error}", file=sys.stderr)
        return 2

if __name__ == "__main__":
    raise SystemExit(main())
