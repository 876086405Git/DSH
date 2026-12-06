"""Exercise the report CLI with synthetic, internally consistent file boundaries."""

import copy
import csv
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


REPORT = Path(__file__).with_name("report.py")
PHASES = ("main_model", "fast_model", "capture", "dispatch", "device_wait", "user_wait", "unallocated")


def ledger(**values):
    return {phase: values.get(phase, 0) for phase in PHASES}


def record(tool, text, identifier=1):
    return {"request": {"jsonrpc": "2.0", "id": identifier, "method": "tools/call",
                        "params": {"name": tool, "arguments": {}}},
            "reply": {"jsonrpc": "2.0", "id": identifier, "result": {
                "isError": tool == "task" and text == "Timed out",
                "content": [{"type": "text", "text": text}]}}, "think_ms": 200}


class ReportTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.task_dir = self.folder / "task"
        self.prefix = self.folder / "comparison"
        self.outputs = [Path(str(self.prefix) + suffix) for suffix in (".tsv", ".md", ".sources.json")]
        self.complete, self.failed = "search-results", "background-collect-one"
        self.baselines = {
            "single": {self.complete: (3, 30, 330), self.failed: (2, 40, 220)},
            "run": {self.complete: (1, 15, 110), self.failed: (2, 45, 230)},
        }
        self.accounting = {
            "single": {self.complete: ledger(main_model=300, capture=30),
                       self.failed: ledger(main_model=200, capture=20)},
            "run": {self.complete: ledger(main_model=100, capture=10),
                    self.failed: ledger(main_model=200, capture=30)},
        }
        self.tasks = {
            self.complete: {
                "scenario": self.complete, "control": "original_scenario",
                "counts": {"main_model_calls": 1, "fast_model_calls": 1, "main_tool_output_chars": 17,
                           "fast_observation_chars": 11, "native_internal_output_chars": 12, "elapsed_ms": 305},
                "main_mcp": [record("task", "Completed task OK")], "dart": {"sends": [{}]},
                "native": {"goal_verified": True, "assertion_failures": [], "timing_complete": True,
                           "time_accounting_ms": ledger(main_model=200, fast_model=100, capture=5),
                           "device_clock_ms": 305, "wait_ms": 0, "model_delay_ms": 300},
            },
            self.failed: {
                "scenario": self.failed, "control": "original_scenario",
                "counts": {"main_model_calls": 2, "fast_model_calls": 0, "main_tool_output_chars": 25,
                           "fast_observation_chars": 0, "native_internal_output_chars": 16, "elapsed_ms": None},
                "main_mcp": [record("screen", "Completed screen"), record("task", "Timed out", 2)],
                "dart": {"sends": []},
                "native": {"goal_verified": False, "assertion_failures": ["Incomplete benchmark time accounting"],
                           "timing_complete": False, "time_accounting_ms": None,
                           "device_clock_ms": 406, "wait_ms": 0, "model_delay_ms": 400},
            },
        }

    def run_report(self):
        for route, rows in self.baselines.items():
            with (self.folder / f"{route}.tsv").open("w") as output:
                output.write("# phone-device-benchmark-v2\n")
                writer = csv.writer(output, delimiter="\t", lineterminator="\n")
                writer.writerow(("scenario", "model_calls", "output_chars", "elapsed_ms", "wait_ms", "user_wait_ms"))
                for key, values in rows.items():
                    writer.writerow((key, *values, 0, 0))
            (self.folder / f"{route}-time.json").write_text(json.dumps(self.accounting[route]))
        for key, result in self.tasks.items():
            path = self.task_dir / key / "result.json"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(result))
        return subprocess.run([
            sys.executable, str(REPORT), "--single", str(self.folder / "single.tsv"),
            "--run", str(self.folder / "run.tsv"), "--task-dir", str(self.task_dir),
            "--single-time", str(self.folder / "single-time.json"),
            "--run-time", str(self.folder / "run-time.json"), "--output-prefix", str(self.prefix),
        ], text=True, capture_output=True, check=False)

    def assert_rejected(self):
        result = self.run_report()
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertTrue(all(not path.exists() for path in self.outputs))
        return result.stderr

    def known_failed_ledger(self):
        native = self.tasks[self.failed]["native"]
        native["time_accounting_ms"] = ledger(main_model=400, capture=10)
        native["device_clock_ms"] = 410

    def test_incomplete_task_keeps_counts_and_only_verified_phase_totals(self):
        result = self.run_report()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {
            "executed": 2, "verified": 1, "outputs": [str(path) for path in self.outputs]})
        lines = self.outputs[0].read_text().splitlines()
        rows = {row["scenario"]: row for row in csv.DictReader(lines[1:], delimiter="\t")}
        self.assertEqual(set(rows), {self.complete, self.failed})
        failed = rows[self.failed]
        self.assertEqual([failed[key] for key in (
            "goal_verified", "task_route", "task_main_calls", "task_fast_calls", "task_main_output_utf16",
            "task_fast_observation_utf16", "task_native_internal_utf16", "task_elapsed_ms")],
            ["false", "screen+task", "2", "0", "25", "0", "16", ""])
        self.assertEqual(rows[self.complete]["task_elapsed_ms"], "305")
        markdown = self.outputs[1].read_text()
        self.assertIn("| task 起步（含明确回退） | 2 | 3 | 1 | 42 | 11 | 未知 |", markdown)
        self.assertIn("| task 起步（含明确回退） | 1 | 1 | 1 | 17 | 11 | 305 |", markdown)
        self.assertIn(f"- `{self.failed}`：Incomplete benchmark time accounting", markdown)
        evidence = json.loads(self.outputs[2].read_text())
        self.assertEqual(evidence["all_scenarios"], sorted(self.tasks))
        self.assertEqual(evidence["verified_scenarios"], [self.complete])
        self.assertEqual(evidence["unknown_elapsed_scenarios"], [self.failed])
        self.assertEqual(evidence["verified_phase_totals_ms"], {
            "single": self.accounting["single"][self.complete], "run": self.accounting["run"][self.complete],
            "task": self.tasks[self.complete]["native"]["time_accounting_ms"]})

    def test_known_task_elapsed_must_match_the_recorded_device_clock(self):
        self.tasks[self.complete]["counts"]["elapsed_ms"] = 304
        self.assertIn("elapsed time and device clock disagree", self.assert_rejected())

    def test_null_task_ledger_requires_unverified_and_unknown_elapsed(self):
        original = copy.deepcopy(self.tasks)
        for condition in ("verified", "known_elapsed"):
            with self.subTest(condition=condition):
                self.tasks = copy.deepcopy(original)
                if condition == "verified":
                    self.tasks[self.failed]["native"].update(goal_verified=True, assertion_failures=[])
                else:
                    self.tasks[self.failed]["counts"]["elapsed_ms"] = 406
                self.assert_rejected()

    def test_null_baseline_ledgers_are_rejected(self):
        original = copy.deepcopy(self.accounting)
        for route in ("single", "run"):
            with self.subTest(route=route):
                self.accounting = copy.deepcopy(original)
                self.accounting[route][self.failed] = None
                self.assert_rejected()

    def test_known_failed_task_ledger_still_requires_reconciliation(self):
        self.known_failed_ledger()
        original = copy.deepcopy(self.tasks)
        for field in ("device_clock_ms", "wait_ms", "model_delay_ms"):
            with self.subTest(field=field):
                self.tasks = copy.deepcopy(original)
                self.tasks[self.failed]["native"][field] += 1
                self.assertIn("ledger does not reconcile", self.assert_rejected())

    def test_known_ledger_with_unknown_complete_elapsed_remains_accepted(self):
        self.known_failed_ledger()
        self.tasks[self.failed]["counts"]["elapsed_ms"] = 410
        self.tasks[self.complete]["counts"]["elapsed_ms"] = None
        self.tasks[self.complete]["native"]["timing_complete"] = False
        result = self.run_report()
        self.assertEqual(result.returncode, 0, result.stderr)
        evidence = json.loads(self.outputs[2].read_text())
        self.assertEqual(evidence["verified_scenarios"], [self.complete])
        self.assertEqual(evidence["unknown_elapsed_scenarios"], [self.complete])
        self.assertIsNone(evidence["verified_phase_totals_ms"])
        self.assertIn("存在完整 elapsed 未知的行，本次不汇总完整时间差分。", self.outputs[1].read_text())

    def test_incomplete_task_does_not_relax_scenario_or_counter_checks(self):
        self.tasks[self.failed]["counts"]["main_model_calls"] = 3
        self.assertIn("Request counters disagree", self.assert_rejected())
        self.tasks[self.failed]["counts"]["main_model_calls"] = 2
        del self.baselines["single"][self.failed]
        self.assertIn("exactly the same distinct scenario keys", self.assert_rejected())


if __name__ == "__main__":
    unittest.main()
