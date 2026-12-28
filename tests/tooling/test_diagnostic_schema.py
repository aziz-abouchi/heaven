import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / 'docs' / 'spec' / 'diagnostic.schema.json'
CONTRACT_PATH = ROOT / 'docs' / 'spec' / '_diagnostic_contract.md'


class DiagnosticSchemaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.schema = json.loads(SCHEMA_PATH.read_text(encoding='utf-8'))
        cls.contract = CONTRACT_PATH.read_text(encoding='utf-8')

    def test_schema_is_valid_json_and_has_stable_core_fields(self) -> None:
        schema = self.schema
        self.assertEqual(schema['$schema'], 'https://json-schema.org/draft/2020-12/schema')
        self.assertEqual(schema['required'], ['code', 'severity', 'message', 'source'])
        self.assertEqual(schema['properties']['severity']['enum'], ['error', 'warning', 'info', 'hint'])
        self.assertTrue(schema['additionalProperties'] is False)

    def test_diagnostic_code_is_stable_and_machine_readable(self) -> None:
        pattern = self.schema['properties']['code']['pattern']
        self.assertEqual(pattern, '^[A-Z][A-Z0-9]{1,7}[0-9]{3,5}$')
        compiled = re.compile(pattern)
        for valid in ('PARSER001', 'TYPE1234', 'QTT0001'):
            self.assertRegex(valid, compiled)
        for invalid in ('parser001', 'E1', 'TYPE-001', 'TYPE'):
            self.assertNotRegex(invalid, compiled)

    def test_proof_statuses_are_not_boolean(self) -> None:
        statuses = self.schema['properties']['proof_status']['enum']
        self.assertEqual(statuses, [
            'not_applicable', 'tested', 'differentially_validated', 'trusted', 'proved'
        ])
        self.assertIn('proof_status', self.schema['properties'])
        self.assertIn('orthogonal', self.contract)
        self.assertIn('Pas de statut `proved` sans vérification', self.contract)

    def test_proved_status_requires_kernel_and_certificate_evidence(self) -> None:
        conditions = self.schema['allOf']
        self.assertEqual(len(conditions), 1)
        condition = conditions[0]
        self.assertEqual(condition['if']['properties']['proof_status']['const'], 'proved')
        self.assertIn('proof_status', condition['if']['required'])
        self.assertIn('data', condition['then']['required'])
        evidence = condition['then']['properties']['data']
        self.assertEqual(
            evidence['required'],
            ['kernel_id', 'kernel_version', 'certificate_digest'],
        )
        for field in evidence['required']:
            self.assertEqual(evidence['properties'][field]['type'], 'string')
            self.assertEqual(evidence['properties'][field]['minLength'], 1)

    def test_ranges_are_non_negative_utf16_positions(self) -> None:
        position = self.schema['$defs']['position']
        self.assertEqual(position['required'], ['line', 'character'])
        self.assertEqual(position['properties']['line']['minimum'], 0)
        self.assertEqual(position['properties']['character']['minimum'], 0)
        self.assertIn('UTF-16', self.contract)

    def test_related_diagnostics_keep_machine_readable_location(self) -> None:
        related = self.schema['properties']['related']
        item = related['items']
        self.assertEqual(item['required'], ['message'])
        self.assertEqual(item['properties']['message']['minLength'], 1)
        self.assertIn('uri', item['properties'])
        self.assertIn('range', item['properties'])


if __name__ == '__main__':
    unittest.main()
