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

    def test_policy_can_fail_on_invalid_xml_without_failing_unlabelled_review_items(self):
        report = {"entries": [
            {"path": "broken.svg", "status": "invalid_xml"},
            {"path": "plain.svg", "status": "needs_review"},
        ]}
        self.assertEqual(["broken.svg: invalid_xml"], AUDIT.policy_violations(report, True, True))
        self.assertEqual([], AUDIT.policy_violations(
            {"entries": [{"path": "plain.svg", "status": "needs_review"}]}, True, True
        ))

    def test_policy_can_fail_on_broken_label_references(self):
        report = {"entries": [{"path": "broken-label.svg", "status": "broken_label_reference"}]}
        self.assertEqual(
            ["broken-label.svg: broken_label_reference"],
            AUDIT.policy_violations(report, False, True),
        )

    def test_malformed_xml_is_reported_without_crashing(self):
        result = AUDIT.inspect_svg("broken.svg", "<svg><title>")
        self.assertEqual("invalid_xml", result["status"])
        self.assertTrue(result["xml_error"])

if __name__ == "__main__":
    unittest.main()
