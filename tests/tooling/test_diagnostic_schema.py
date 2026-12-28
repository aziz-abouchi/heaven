import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / 'docs' / 'spec' / 'diagnostic.schema.json'

class DiagnosticSchemaTests(unittest.TestCase):
    def test_schema_is_valid_json_and_has_stable_core_fields(self) -> None:
        schema = json.loads(SCHEMA_PATH.read_text(encoding='utf-8'))
        self.assertEqual(schema['$schema'], 'https://json-schema.org/draft/2020-12/schema')
        self.assertEqual(schema['required'], ['code', 'severity', 'message', 'source'])
        self.assertEqual(schema['properties']['severity']['enum'], ['error', 'warning', 'info', 'hint'])

    def test_proof_statuses_are_not_boolean(self) -> None:
        schema = json.loads(SCHEMA_PATH.read_text(encoding='utf-8'))
        self.assertEqual(schema['properties']['proof_status']['enum'],
                         ['not_applicable', 'tested', 'differentially_validated', 'trusted', 'proved'])

if __name__ == '__main__':
    unittest.main()
