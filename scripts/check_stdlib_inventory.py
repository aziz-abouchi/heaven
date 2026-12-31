#!/usr/bin/env python3
"""Check that the Heaven library file inventory stays synchronized."""
from pathlib import Path
import json
import sys

ROOT = Path(__file__).resolve().parents[1]
manifest_path = ROOT / "docs/stdlib/inventory.json"
doc_path = ROOT / "docs/stdlib/INVENTORY.md"
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
modules = manifest.get("modules", [])
declared = [item["path"] for item in modules]
roots = ("stdlib", "core/std", "lib/std")
actual = sorted(
    path.relative_to(ROOT).as_posix()
    for root in roots
    for path in (ROOT / root).rglob("*.hvn")
)
errors = []
if len(declared) != len(set(declared)):
    errors.append("duplicate module path in inventory manifest")
if sorted(declared) != actual:
    missing = sorted(set(actual) - set(declared))
    stale = sorted(set(declared) - set(actual))
    if missing:
        errors.append("library files missing from inventory: " + ", ".join(missing))
    if stale:
        errors.append("inventory paths missing from repository: " + ", ".join(stale))
for item in modules:
    if item.get("status") not in {"legacy", "audit-pending"}:
        errors.append("invalid inventory status for " + item.get("path", "<unknown>"))
    if not item.get("family") or not item.get("note"):
        errors.append("incomplete inventory metadata for " + item.get("path", "<unknown>"))
doc = doc_path.read_text(encoding="utf-8")
for path in declared:
    if f"`{path}`" not in doc:
        errors.append("inventory page does not list " + path)
if errors:
    print("library inventory check failed:")
    for error in errors:
        print(" - " + error)
    sys.exit(1)
print(f"library inventory check passed: {len(actual)} modules ({sum(1 for x in modules if x['status'] == 'legacy')} legacy, {sum(1 for x in modules if x['status'] == 'audit-pending')} pending audit).")
