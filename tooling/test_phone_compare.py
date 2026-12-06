"""Synthetic contract tests; no real-device measurements or success claims."""
from decimal import Decimal
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import phone_compare as pc


def summary(rows, version=1):
    metrics = pc.BENCHMARK_METRICS + (pc.BENCHMARK_EXTRA if version == 2 else ())
    header = f"# phone-device-benchmark-v{version}\n" + "\t".join(("scenario",) + metrics) + "\n"
    return header + "".join("\t".join(map(str, row)) + "\n" for row in rows)


def event_report(rows):
    return ("# phone-device-benchmark-events-v1\n"
            "scenario\tbucket_start_ms\tevent_type\tevents\twait_events\tnoise_events\n"
            + "".join("\t".join(map(str, row)) + "\n" for row in rows))


def native_export():
    return dict(schema_version=1, source="runtime_counter",
                trace_id="3739a822-c34b-40ae-a0d0-2c9ae5650633-8", task_id=2, completed=True,
                calls_truncated=False, waits_truncated=False, elapsed_scope="native_task", model_scope="engine_turn",
                metrics=dict(model_calls=None, input_tokens=None, output_tokens=None, cached_input_tokens=None,
                             misoperations=None, main_interruptions=None),
                elapsed_ms=400, phone_ms=160, user_wait_ms=40, model_engine_ms=200,
                model_ms=None, engine_model_ms=30, tool_calls=2,
                calls=[dict(response_chars=7), dict(response_chars=11)],
                model_requests=[dict(observation="engine_attempt", input_tokens=100, output_tokens=10)])


class PhoneCompareTest(unittest.TestCase):
    def rows(self, before, after):
        return {row[:2]: row[2:] for row in pc.compare(pc.benchmark(before), pc.benchmark(after))}

    def test_deltas_are_after_minus_before_with_exact_percent(self):
        before = summary([("search", 10, 4, 333, 100, 0, 700, 1)])
        after = summary([("search", 6, 6, 334, 50, 0, 600, 1)])
        rows = self.rows(before, after)
        self.assertEqual(rows[("search", "model_calls")], (10, 6, -4, Decimal("-40.00")))
        self.assertEqual(rows[("search", "screen_reads")], (4, 6, 2, Decimal("50.00")))
        self.assertEqual(rows[("search", "wait_ms")][-1], Decimal("0.30"))
        self.assertEqual(rows[("search", "user_wait_ms")], (0, 0, 0, None))

    def test_zero_baseline_does_not_invent_infinite_improvement(self):
        before = summary([("search", 0, 0, 0, 0, 0, 0, 0)])
        after = summary([("search", 1, 1, 1, 1, 1, 1, 1)])
        rows = pc.compare(pc.benchmark(before), pc.benchmark(after))
        self.assertTrue(all(row[-2:] == (1, None) for row in rows))
        self.assertIn("search\tmodel_calls\t0\t1\t+1\tunknown", pc.render(rows, "benchmark", "tsv"))

    def test_scenario_union_is_sorted_and_missing_is_not_zero(self):
        before = summary([("zed", 1, 1, 1, 1, 1, 1, 1)])
        after = summary([("alpha", 2, 2, 2, 2, 2, 2, 2)])
        rows = pc.compare(pc.benchmark(before), pc.benchmark(after))
        self.assertEqual(rows[0], ("alpha", "model_calls", "missing", 2, None, None))
        self.assertEqual(rows[7], ("zed", "model_calls", 1, "missing", None, None))

    def test_v1_and_v2_compare_common_columns_and_leave_new_columns_unknown(self):
        old = summary([("search", 3, 7, 760, 620, 0, 1435, 2)])
        new = summary([("search", 3, 7, 760, 620, 0, 1435, 2, 50, 2, 0, 0, 8, 6, 3)], 2)
        rows = self.rows(old, new)
        self.assertEqual(len(rows), 14)
        self.assertEqual(rows[("search", "wait_ms")], (760, 760, 0, Decimal("0.00")))
        self.assertEqual(rows[("search", "capture_nodes")], (None, 50, None, None))
        self.assertEqual(self.rows(new, old)[("search", "events")], (8, None, None, None))

    def test_event_buckets_are_numeric_sorted_and_sparse_rows_remain_missing(self):
        before = pc.benchmark(event_report([("search", 10000, "text_changed", 5, 1, 5),
                                            ("search", 2000, "content_changed", 3, 3, 0)]))
        after = pc.benchmark(event_report([("search", 2000, "content_changed", 2, 2, 0)]))
        rows = pc.compare(before, after)
        self.assertEqual(rows[0], ("search", 2000, "content_changed", "events", 3, 2, -1, Decimal("-33.33")))
        self.assertEqual(rows[3], ("search", 10000, "text_changed", "events", 5, "missing", None, None))
        self.assertIn("search\t2000\tcontent_changed\tevents\t3\t2\t-1\t-33.33%", pc.render(rows, "events", "tsv"))
        self.assertEqual(pc.benchmark(event_report([])).rows, {})

    def test_malformed_benchmark_cannot_shift_or_duplicate_columns(self):
        valid = summary([("search", 1, 1, 1, 1, 1, 1, 1)])
        variants = [valid.replace("benchmark-v1", "benchmark-v3"), valid.replace("wait_ms\t", "unknown\t", 1),
                    valid + valid.splitlines()[-1] + "\n", valid.replace("search", "private|text"), summary([])]
        for value in (-1, True, 0.5, 2**53):
            variants.append(summary([("search", value, 1, 1, 1, 1, 1, 1)]))
        for text in variants:
            with self.subTest(text=text[:50]), self.assertRaises(pc.Invalid):
                pc.benchmark(text)

    def test_event_buckets_require_known_types_nonzero_counts_and_subset_bounds(self):
        variants = [("search", 1, "content_changed", 1, 1, 0), ("search", 0, "unknown", 1, 1, 0),
                    ("search", 0, "content_changed", 0, 0, 0), ("search", 0, "content_changed", 1, 2, 0),
                    ("search", 0, "content_changed", 1, 0, 2)]
        for row in variants:
            with self.subTest(row=row), self.assertRaises(pc.Invalid):
                pc.benchmark(event_report([row]))
        with self.assertRaisesRegex(pc.Invalid, "duplicate_benchmark_row"):
            pc.benchmark(event_report([("search", 0, "text_changed", 1, 0, 1)] * 2))

    def test_native_uses_exported_counters_without_guessing_from_attempts(self):
        data = native_export()
        data["model_requests"] *= 20
        row = pc.native(data, "search").rows[("search",)]
        self.assertEqual((row["tool_calls"], row["output_chars"], row["elapsed_ms"]), (2, 18, 400))
        self.assertEqual((row["phone_ms"], row["user_wait_ms"], row["model_engine_ms"]), (160, 40, 200))
        for name in ("model_calls", "input_tokens", "output_tokens", "cached_input_tokens", "screen_reads", "wait_ms"):
            self.assertIsNone(row[name], name)

    def test_known_counts_are_preserved_without_adding_cached_input(self):
        data = native_export()
        # A protocol fixture only; the current Dart producer leaves all four unknown.
        data["metrics"].update(model_calls=2, input_tokens=100, output_tokens=10, cached_input_tokens=25)
        row = pc.native(data, "search").rows[("search",)]
        self.assertEqual(row["input_tokens"], 100)
        self.assertEqual(row["cached_input_tokens"], 25)
        data["metrics"]["cached_input_tokens"] = 101
        with self.assertRaisesRegex(pc.Invalid, "cached_input_exceeds_input"):
            pc.native(data, "search")

    def test_incomplete_call_or_wait_evidence_never_becomes_a_total(self):
        data = native_export()
        data.update(calls_truncated=True, tool_calls=3)
        row = pc.native(data, "search").rows[("search",)]
        self.assertEqual((row["tool_calls"], row["user_wait_ms"]), (3, 40))
        for metric in ("output_chars", "phone_ms", "model_engine_ms"):
            self.assertIsNone(row[metric])
        data = native_export()
        data["waits_truncated"] = True
        row = pc.native(data, "search").rows[("search",)]
        for metric in ("phone_ms", "user_wait_ms", "model_engine_ms"):
            self.assertIsNone(row[metric])
        self.assertEqual((row["elapsed_ms"], row["output_chars"]), (400, 18))

    def test_native_must_be_completed_and_have_valid_scope_and_coverage(self):
        variants = [dict(completed=False), dict(completed=1), dict(schema_version=True), dict(schema_version=2),
                    dict(elapsed_scope="engine_turn"), dict(model_scope="physical_guess"), dict(calls_truncated=1),
                    dict(tool_calls=3), dict(elapsed_ms=None), dict(phone_ms=161), dict(user_wait_ms=401),
                    dict(trace_id="private-text"), dict(task_id=True)]
        for changes in variants:
            data = native_export()
            data.update(changes)
            with self.subTest(changes=changes), self.assertRaises(pc.Invalid):
                pc.native(data, "search")
        data = native_export()
        data["task_id"] = None
        self.assertEqual(pc.native(data, "search").kind, "native")

    def test_native_unknown_scope_and_manual_metrics_cannot_claim_counts(self):
        for metric, value in (("model_calls", True), ("input_tokens", -1), ("output_tokens", 2**53),
                              ("misoperations", 0), ("main_interruptions", 0)):
            data = native_export()
            data["metrics"][metric] = value
            with self.subTest(metric=metric), self.assertRaises(pc.Invalid):
                pc.native(data, "search")
        data = native_export()
        data["model_scope"] = "unknown"
        data["metrics"]["model_calls"] = 0
        with self.assertRaisesRegex(pc.Invalid, "unknown_model_scope_has_counters"):
            pc.native(data, "search")

    def test_mixed_evidence_kinds_cannot_be_compared(self):
        benchmark = pc.benchmark(summary([("task", 1, 1, 1, 1, 1, 1, 1)]))
        for other in (pc.native(native_export(), "task"), pc.benchmark(event_report([]))):
            with self.assertRaisesRegex(pc.Invalid, "incompatible_report_kinds"):
                pc.compare(benchmark, other)

    def test_json_duplicates_nonfinite_oversized_numbers_and_encoding_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "native.json"
            for raw in (b'{"a":1,"a":2}', b'{"a":NaN}', b'{"a":Infinity}', b'{"a":' + b'1' * 5000 + b'}', b'\xff'):
                path.write_bytes(raw)
                with self.subTest(raw=raw[:20]), self.assertRaises(pc.Invalid):
                    pc.load(path)
            path.write_bytes(b" " * (pc.MAX_FILE + 1))
            with self.assertRaisesRegex(pc.Invalid, "report_too_large"):
                pc.load(path)

    def test_cli_writes_table_after_validation_and_never_overwrites_inputs(self):
        with tempfile.TemporaryDirectory() as directory:
            before, after, output = (Path(directory) / name for name in ("before.json", "after.json", "table.md"))
            data = native_export()
            before.write_text(json.dumps(data), encoding="utf-8")
            data["calls"][0]["response_chars"] = 3
            after.write_text(json.dumps(data), encoding="utf-8")
            command = [sys.executable, str(Path(pc.__file__)), str(before), str(after), "--scenario", "search"]
            result = subprocess.run(command + ["--output", str(output)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, "")
            self.assertIn("| search | output_chars | 18 | 14 | -4 | -22.22% |", output.read_text(encoding="utf-8"))
            original = before.read_bytes()
            rejected = subprocess.run(command + ["--output", str(before)], capture_output=True, text=True)
            self.assertEqual((rejected.returncode, rejected.stderr), (2, "invalid: output_is_input\n"))
            self.assertEqual(before.read_bytes(), original)
            linked = Path(directory) / "input-alias.tsv"
            linked.hardlink_to(before)
            after_original = after.read_bytes()
            rejected = subprocess.run(command + ["--output", str(linked)], capture_output=True, text=True)
            self.assertEqual((rejected.returncode, rejected.stderr), (2, "invalid: output_is_input\n"))
            self.assertEqual(before.read_bytes(), original)
            self.assertEqual(after.read_bytes(), after_original)
            after.write_text('{"secret":"do-not-echo"}', encoding="utf-8")
            preserved = output.read_bytes()
            rejected = subprocess.run(command + ["--output", str(output)], capture_output=True, text=True)
            self.assertEqual((rejected.returncode, rejected.stderr), (2, "invalid: invalid_native_fields\n"))
            self.assertNotIn("do-not-echo", rejected.stdout + rejected.stderr)
            self.assertEqual(output.read_bytes(), preserved)


if __name__ == "__main__":
    unittest.main()
