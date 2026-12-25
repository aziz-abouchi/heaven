import unittest

from metrics import parse_extra_stats


class ParseExtraStatsTests(unittest.TestCase):
    def test_parses_energy_temperature_and_peak_rss(self):
        record = {"energy_available": None, "temperature_available": None}
        output = """[BENCH-QBE] extras
  rss pic       : 4096 KB
  energy total  : 123456 uJ  (61728.0 uJ/run)
  temp debut    : 41.0 C
  temp fin      : 43.5 C  (delta 2.5 C)
"""
        parse_extra_stats(output, record)
        self.assertEqual(record["rss_peak_kb"], 4096)
        self.assertIs(record["energy_available"], True)
        self.assertEqual(record["energy_total_uj"], 123456.0)
        self.assertEqual(record["energy_per_run_uj"], 61728.0)
        self.assertIs(record["temperature_available"], True)
        self.assertEqual(record["temp_start_c"], 41.0)
        self.assertEqual(record["temp_end_c"], 43.5)
        self.assertEqual(record["temp_delta_c"], 2.5)

    def test_preserves_unavailable_measurements_as_unavailable(self):
        record = {"energy_available": None, "temperature_available": None}
        output = """[BENCH-WASM] extras
  rss pic       : 0 KB
  energy        : indisponible (RAPL inaccessible)
  temp debut    : 0.0 C
  temp fin      : 0.0 C  (delta 0.0 C)
"""
        parse_extra_stats(output, record)
        self.assertIs(record["energy_available"], False)
        self.assertIs(record["temperature_available"], False)
        self.assertNotIn("energy_total_uj", record)
        self.assertNotIn("temp_delta_c", record)

    def test_does_not_invent_absent_metrics(self):
        record = {"energy_available": None, "temperature_available": None}
        parse_extra_stats("benchmark output without physical metrics", record)
        self.assertIsNone(record["energy_available"])
        self.assertIsNone(record["temperature_available"])
        self.assertNotIn("rss_peak_kb", record)


if __name__ == "__main__":
    unittest.main()
