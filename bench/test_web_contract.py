import json
import unittest

from web_contract import normalize_report, normalize_json


def sample_report():
    return {
        "schema_version": 1,
        "suite": "smoke",
        "created_utc": "2026-12-29T12:00:00+00:00",
        "environment": {
            "commit": "abc123", "os": "Linux", "machine": "x86_64",
            "cpu_source": "/proc/<pid>/stat utime+stime sampled at 1ms",
            "rss_source": "/proc/<pid>/status VmHWM/VmRSS sampled at 1ms",
            "energy_source": "Linux powercap package counter when readable",
        },
        "method": {"execution": "fresh-process"},
        "workloads": [{
            "id": "fib",
            "implementations": [{
                "language": "Heaven", "compiler": "heaven", "status": "success",
                "source_sha256": "deadbeef", "compiler_version": "Zig 0.15.2",
                "build_seconds": 0.2, "build_returncode": 0,
                "compile_command": ["heaven", "build"], "run_command": ["heaven", "run"],
                "warmup_status": "success", "warmup_stdout": "ok",
                "wall_median_seconds": 0.01, "wall_p95_seconds": 0.012,
                "throughput_units_per_second": 100.0, "cpu_median_seconds": 0.004,
                "rss_median_kib": 512, "energy_median_uj": None,
                "cpu_available": True, "rss_available": True, "energy_available": False,
                "allocation_count": None, "allocated_bytes": None, "copied_bytes": None,
                "allocation_count_reason": "not_collected: campaign does not collect HEAVEN_ALLOC_STATS",
                "allocated_bytes_reason": "not_collected: campaign does not collect HEAVEN_ALLOC_STATS",
                "copied_bytes_reason": "not_instrumented: copy operations are not attributed",
                "pareto_axes": ["wall_median_seconds", "rss_median_kib"],
                "pareto_dominated": False,
                "runs": [{
                    "status": "success", "wall_seconds": 0.01, "cpu_seconds": 0.004,
                    "rss_peak_kib": 512, "cpu_source": "wait4_rusage_direct_child",
                    "rss_source": "wait4_ru_maxrss_direct_child_linux_kib",
                }],
            }]
        }],
    }


class WebContractTests(unittest.TestCase):
    def test_normalizes_real_values_and_preserves_metric_scope_and_source(self):
        result = normalize_report(sample_report())
        record = result["records"][0]
        self.assertEqual(result["commit"], "abc123")
        self.assertEqual(record["metrics"]["wall_median"]["value"], 0.01)
        self.assertEqual(record["metrics"]["rss_median"]["unit"], "KiB")
        self.assertEqual(record["metrics"]["cpu_median"]["source"], "wait4_rusage_direct_child")
        self.assertEqual(record["metrics"]["rss_median"]["source"],
                         "wait4_ru_maxrss_direct_child_linux_kib")
        self.assertEqual(record["metrics"]["cpu_median"]["scope"], "direct_child_process")
        self.assertEqual(record["metrics"]["energy_median"]["scope"], "package")
        self.assertEqual(record["metrics"]["energy_median"]["status"], "unavailable")
        self.assertIsNone(record["metrics"]["energy_median"]["value"])
        self.assertEqual(record["samples"], sample_report()["workloads"][0]["implementations"][0]["runs"])

    def test_uninstrumented_metrics_preserve_null_and_explain_why(self):
        metrics = normalize_report(sample_report())["records"][0]["metrics"]
        for name, reason in (
            ("allocation_count", "campaign does not collect HEAVEN_ALLOC_STATS"),
            ("allocated_bytes", "campaign does not collect HEAVEN_ALLOC_STATS"),
            ("copied_bytes", "copy operations are not attributed"),
        ):
            with self.subTest(metric=name):
                self.assertIsNone(metrics[name]["value"])
                expected_status = "not_instrumented" if name == "copied_bytes" else "not_collected"
                self.assertEqual(metrics[name]["status"], expected_status)
                self.assertIn(reason, metrics[name]["reason"])

    def test_environment_sources_are_fallback_and_metadata_survives(self):
        report = sample_report()
        impl = report["workloads"][0]["implementations"][0]
        impl["runs"] = []
        metrics = normalize_report(report)["records"][0]["metrics"]
        record = normalize_report(report)["records"][0]
        self.assertEqual(metrics["cpu_median"]["source"], report["environment"]["cpu_source"])
        self.assertEqual(metrics["rss_median"]["source"], report["environment"]["rss_source"])
        self.assertEqual(metrics["energy_median"]["source"], report["environment"]["energy_source"])
        self.assertEqual(record["toolchain"]["compiler_version"], "Zig 0.15.2")
        self.assertEqual(record["build"]["build_returncode"], 0)
        self.assertEqual(record["warmup"]["warmup_status"], "success")
        self.assertIn("pareto_axes", record["pareto"])

    def test_null_without_negative_probe_is_not_reported_not_unavailable(self):
        report = sample_report()
        impl = report["workloads"][0]["implementations"][0]
        impl["energy_available"] = None
        metric = normalize_report(report)["records"][0]["metrics"]["energy_median"]
        self.assertEqual(metric["status"], "not_reported")
        self.assertIsNone(metric["value"])

    def test_measured_zero_is_not_unavailable(self):
        report = sample_report()
        report["workloads"][0]["implementations"][0]["rss_median_kib"] = 0
        metric = normalize_report(report)["records"][0]["metrics"]["rss_median"]
        self.assertEqual(metric["value"], 0)
        self.assertEqual(metric["status"], "measured")

    def test_rejects_boolean_schema_version(self):
        report = sample_report()
        report["schema_version"] = True
        with self.assertRaisesRegex(ValueError, "schema_version"):
            normalize_report(report)

    def test_rejects_non_finite_metric_and_sample_values(self):
        for value in (float("nan"), float("inf"), float("-inf")):
            report = sample_report()
            report["workloads"][0]["implementations"][0]["cpu_median_seconds"] = value
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "finite"):
                normalize_report(report)
            report = sample_report()
            report["workloads"][0]["implementations"][0]["runs"][0]["cpu_seconds"] = value
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "finite"):
                normalize_report(report)

    def test_rejects_malformed_samples_and_entries(self):
        for samples in (None, {}, ["not-an-object"]):
            report = sample_report()
            report["workloads"][0]["implementations"][0]["runs"] = samples
            with self.subTest(samples=samples), self.assertRaises(ValueError):
                normalize_report(report)
        for workloads in ([None], [{"id": "bad", "implementations": [None]}]):
            report = sample_report()
            report["workloads"] = workloads
            with self.subTest(workloads=workloads), self.assertRaises(ValueError):
                normalize_report(report)

    def test_rejects_boolean_metric_values_and_non_finite_metadata(self):
        report = sample_report()
        report["workloads"][0]["implementations"][0]["rss_median_kib"] = True
        with self.assertRaisesRegex(ValueError, "finite number"):
            normalize_report(report)
        report = sample_report()
        report["method"]["custom_metadata"] = {"nested": [float("nan")]}
        with self.assertRaisesRegex(ValueError, "finite"):
            normalize_report(report)

    def test_run_id_is_content_deterministic(self):
        report = sample_report()
        self.assertEqual(normalize_report(report)["run_id"], normalize_report(report)["run_id"])
        changed = sample_report()
        changed["environment"]["commit"] = "different"
        self.assertNotEqual(normalize_report(report)["run_id"], normalize_report(changed)["run_id"])

    def test_rejects_unknown_runner_schema(self):
        with self.assertRaises(ValueError):
            normalize_report({"schema_version": 2, "workloads": []})

    def test_json_adapter_emits_parseable_versioned_envelope(self):
        encoded = normalize_json(json.dumps(sample_report()))
        self.assertEqual(json.loads(encoded)["schema_version"], 1)

    def test_json_adapter_rejects_non_finite_constants(self):
        with self.assertRaisesRegex(ValueError, "non-finite"):
            normalize_json('{"schema_version":1,"value":NaN}')


    def test_unknown_process_metric_scope_is_not_guessed(self):
        report = sample_report()
        impl = report["workloads"][0]["implementations"][0]
        impl["runs"] = []
        impl.pop("cpu_scope", None)
        impl.pop("rss_scope", None)
        env = report["environment"]
        env.pop("rss_source", None)
        metrics = normalize_report(report)["records"][0]["metrics"]
        self.assertIsNone(metrics["cpu_median"]["scope"])
        self.assertIsNone(metrics["rss_median"]["scope"])


if __name__ == "__main__":
    unittest.main()
