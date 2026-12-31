import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("svg_accessibility_audit", ROOT / "scripts" / "svg_accessibility_audit.py")
AUDIT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(AUDIT)

class SvgAccessibilityAuditTests(unittest.TestCase):
    def test_named_image_requires_resolved_label_reference(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="t d"><title id="t">Graph</title><desc id="d">A graph.</desc></svg>'
        self.assertEqual("named_image", AUDIT.inspect_svg("graph.svg", svg)["status"])

    def test_broken_label_reference_is_reported(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="missing"><title id="t">Graph</title></svg>'
        result = AUDIT.inspect_svg("graph.svg", svg)
        self.assertEqual("broken_label_reference", result["status"])
        self.assertEqual(["missing"], result["missing_label_ids"])

    def test_explicit_decorative_image_is_distinguished(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" aria-hidden="true"><path d="M0 0"/></svg>'
        self.assertEqual("decorative_explicit", AUDIT.inspect_svg("icon.svg", svg)["status"])

    def test_unlabelled_svg_requires_review(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0"/></svg>'
        self.assertEqual("needs_review", AUDIT.inspect_svg("diagram.svg", svg)["status"])


    def test_duplicate_ids_are_reported(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="t"><title id="t">Graph</title><desc id="t">Duplicate id.</desc></svg>'
        result = AUDIT.inspect_svg("duplicate.svg", svg)
        self.assertEqual("duplicate_id_or_metadata", result["status"])
        self.assertEqual(["t"], result["duplicate_ids"])

    def test_title_must_be_referenced_by_accessible_name(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img"><title id="t">Graph</title></svg>'
        self.assertEqual("unreferenced_title", AUDIT.inspect_svg("graph.svg", svg)["status"])

    def test_description_must_be_referenced(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="t"><title id="t">Graph</title><desc id="d">A graph.</desc></svg>'
        self.assertEqual("unreferenced_description", AUDIT.inspect_svg("graph.svg", svg)["status"])

    def test_aria_describedby_is_validated(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="t" aria-describedby="missing"><title id="t">Graph</title><desc id="d">A graph.</desc></svg>'
        result = AUDIT.inspect_svg("graph.svg", svg)
        self.assertEqual("broken_label_reference", result["status"])
        self.assertEqual(["missing"], result["missing_description_ids"])

    def test_unescaped_ampersand_is_invalid_xml(self):
        result = AUDIT.inspect_svg("broken.svg", '<svg><title>GREEN & FAST</title></svg>')
        self.assertEqual("invalid_xml", result["status"])

    def test_malformed_xml_is_reported_without_crashing(self):
        result = AUDIT.inspect_svg("broken.svg", "<svg><title>")
        self.assertEqual("invalid_xml", result["status"])
        self.assertTrue(result["xml_error"])

if __name__ == "__main__":
    unittest.main()
