import json
import unittest

from web_contract import normalize_report, normalize_json


def sample_report():
    return {
        "schema_version": 1,
        "suite": "smoke",
        "created_utc": "2026-12-29T12:00:00+00:00",
        "environment": {"commit": "abc123", "os": "Linux", "machine": "x86_64"},
        "method": {"execution": "fresh-process"},
        "workloads": [{
            "id": "fib",
            "implementations": [{
                "language": "Heaven",
                "compiler": "heaven",
                "status": "success",
                "source_sha256": "deadbeef",
                "wall_median_seconds": 0.01,
                "wall_p95_seconds": 0.012,
                "throughput_units_per_second": 100.0,
                "cpu_median_seconds": 0.004,
                "rss_median_kib": 512,
                "energy_median_uj": None,
                "allocation_count": None,
                "allocated_bytes": None,
                "runs": [{"status": "success", "wall_seconds": 0.01}],
            }]
        }],
    }


class WebContractTests(unittest.TestCase):
    def test_normalizes_real_values_and_preserves_metric_scope(self):
        result = normalize_report(sample_report())
        record = result["records"][0]
        self.assertEqual(result["commit"], "abc123")
        self.assertEqual(record["metrics"]["wall_median"]["value"], 0.01)
        self.assertEqual(record["metrics"]["rss_median"]["unit"], "KiB")
        self.assertEqual(record["metrics"]["energy_median"]["scope"], "package")
        self.assertEqual(record["metrics"]["energy_median"]["status"], "unavailable")
        self.assertIsNone(record["metrics"]["energy_median"]["value"])
        self.assertEqual(record["samples"], [{"status": "success", "wall_seconds": 0.01}])

    def test_measured_zero_is_not_unavailable(self):
        report = sample_report()
        report["workloads"][0]["implementations"][0]["rss_median_kib"] = 0
        metric = normalize_report(report)["records"][0]["metrics"]["rss_median"]
        self.assertEqual(metric["value"], 0)
        self.assertEqual(metric["status"], "measured")

    def test_run_id_is_content_deterministic(self):
        report = sample_report()
        self.assertEqual(normalize_report(report)["run_id"], normalize_report(report)["run_id"])
        changed = sample_report()
        changed["environment"]["commit"] = "different"
        self.assertNotEqual(normalize_report(report)["run_id"],
                            normalize_report(changed)["run_id"])

    def test_rejects_unknown_runner_schema(self):
        with self.assertRaises(ValueError):
            normalize_report({"schema_version": 2, "workloads": []})

    def test_json_adapter_emits_parseable_versioned_envelope(self):
        encoded = normalize_json(json.dumps(sample_report()))
        self.assertEqual(json.loads(encoded)["schema_version"], 1)


if __name__ == "__main__":
    unittest.main()
