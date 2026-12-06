"""Reporting preserves the fixed cohort, unavailable runs and failed replays."""

import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from delay_sensitivity import CASES, PHASES
from replay import main, summarize


def metrics(calls=1):
    return {
        "goal_verified": True, "main_model_calls": calls, "fast_model_calls": 0,
        "main_tool_output_chars": 10, "fast_observation_chars": 0,
        "elapsed_ms": calls * 2000,
        "time_accounting_ms": {phase: calls * 2000 if phase == "main_model" else 0 for phase in PHASES},
        "assertion_failures": [], "timing_complete": True,
    }


def measurement():
    rows = [{"scenario": key, "read_plan": metrics(),
             "compilation": {"status": "not_compiled", "reason": "test fixture has no script"},
             "replay": None} for key in CASES]
    rows[0]["compilation"] = {"status": "compiled", "reason": None}
    rows[0]["replay"] = {**metrics(), "replay_succeeded": True, "stopped_at": None,
                         "recovery_main_model_calls": 0, "recovery_attempted": False}
    return {"schema_version": 1, "route": "replay", "main_delay_ms": 2000,
            "fast_delay_ms": 500, "rows": rows}


class ReplayReportTest(unittest.TestCase):
    def test_uncompiled_cases_remain_and_do_not_become_zero_cost_replays(self):
        data = measurement()
        before = copy.deepcopy(data)
        result = summarize(data)
        self.assertEqual(24, result["scenario_count"])
        self.assertEqual(23, len(result["not_compiled"]))
        self.assertEqual([CASES[0]], result["compiled_scenarios"])
        self.assertEqual(1, result["compiled_subset"]["replay"]["scenario_count"])
        self.assertEqual(0, result["compiled_subset"]["delta_elapsed_ms"])
        self.assertEqual(before, data)

    def test_failed_replay_stays_in_compiled_subset_and_blocks_elapsed_claim(self):
        data = measurement()
        replay = data["rows"][0]["replay"]
        replay.update(goal_verified=False, replay_succeeded=False, stopped_at=1,
                      recovery_main_model_calls=1, recovery_attempted=True,
                      assertion_failures=["original checkpoint is not satisfied"])
        result = summarize(data)["compiled_subset"]
        self.assertEqual(1, result["scenario_count"])
        self.assertEqual([CASES[0]], result["failed_goals"])
        self.assertFalse(result["eligible_for_elapsed_comparison"])
        self.assertIsNone(result["delta_elapsed_ms"])

    def test_missing_or_duplicate_case_cannot_shrink_the_cohort(self):
        for change in (lambda rows: rows.pop(), lambda rows: rows.append(copy.deepcopy(rows[0]))):
            data = measurement()
            change(data["rows"])
            with self.assertRaises(ValueError):
                summarize(data)

    def test_ledger_mismatch_is_rejected_and_unknown_is_preserved(self):
        data = measurement()
        data["rows"][0]["replay"]["elapsed_ms"] += 1
        with self.assertRaisesRegex(ValueError, "reconcile"):
            summarize(data)
        data = measurement()
        data["rows"][0]["replay"].update(elapsed_ms=None, time_accounting_ms=None, timing_complete=False)
        result = summarize(data)["compiled_subset"]
        self.assertIsNone(result["replay"]["elapsed_ms"])
        self.assertIsNone(result["delta_elapsed_ms"])


class NativeWouldStart(Exception):
    """Stop at the process boundary; these tests do not simulate measurements."""


class ReplaySourceTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.git("init", "-q")
        self.source = self.repo / "app/android/app/src/test/Fixture.kt"
        self.source.parent.mkdir(parents=True)
        self.source.write_text("val delayMs = 100\n", encoding="utf-8")
        (self.repo / ".gitignore").write_text("app/android/build/\n", encoding="utf-8")
        (self.repo / "README.md").write_text("documentation\n", encoding="utf-8")
        self.git("add", ".")
        self.git("-c", "user.name=Replay test", "-c", "user.email=replay-test@example.invalid",
                 "commit", "-qm", "fixture")
        head, tree = self.git("rev-parse", "HEAD", "HEAD^{tree}").splitlines()
        state = {"source_head": head, "source_tree": tree, "git_status": ""}
        self.runtime = {"source_head": head, "source_tree": tree, "source_guard": {
            "schema_version": 1,
            "paths": ["app/android", "tooling/phone_task_benchmark", "app/pubspec.yaml", "app/pubspec.lock"],
            "build_start": dict(state), "export": dict(state),
        }}
        self.attempts = 0

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.repo, text=True)

    def attempt(self, runtime=None):
        self.attempts += 1
        metadata = self.root / "runtime.json"
        metadata.write_text(json.dumps(self.runtime if runtime is None else runtime), encoding="utf-8")
        argv = ["replay.py", "--native-classpath", str(metadata),
                "--out", str(self.root / f"out-{self.attempts}")]
        with patch("replay.REPO", self.repo), patch("sys.argv", argv), \
                patch("replay.native_command", side_effect=NativeWouldStart):
            main()

    def test_dirty_tracked_staged_and_untracked_sources_block_launch(self):
        self.source.write_text("val delayMs = 900\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "dirty"):
            self.attempt()
        self.git("add", str(self.source))
        with self.assertRaisesRegex(ValueError, "dirty"):
            self.attempt()
        self.git("restore", "--staged", "--worktree", str(self.source))
        added = self.source.with_name("ExtraFixture.kt")
        added.write_text("val extraDelayMs = 900\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "dirty"):
            self.attempt()

    def test_restoring_sources_does_not_validate_an_unguarded_runtime(self):
        legacy = {key: value for key, value in self.runtime.items() if key != "source_guard"}
        self.source.write_text("val delayMs = 900\n", encoding="utf-8")
        # Old exports contain only commit IDs, even if compilation consumed this edit.
        metadata_from_dirty_build = copy.deepcopy(legacy)
        self.git("restore", str(self.source))
        self.assertEqual("", self.git("status", "--porcelain"))
        with self.assertRaisesRegex(ValueError, "before compilation and export"):
            self.attempt(metadata_from_dirty_build)

    def test_both_export_checks_and_their_scope_must_match(self):
        for stage in ("build_start", "export"):
            for field, value in (("source_head", "0" * 40), ("source_tree", "0" * 40),
                                 ("git_status", " M app/android/app/src/test/Fixture.kt\n")):
                with self.subTest(stage=stage, field=field):
                    runtime = copy.deepcopy(self.runtime)
                    runtime["source_guard"][stage][field] = value
                    with self.assertRaisesRegex(ValueError, "before compilation and export"):
                        self.attempt(runtime)
        runtime = copy.deepcopy(self.runtime)
        runtime["source_guard"]["paths"] = ["app/android/app/src/test"]
        with self.assertRaisesRegex(ValueError, "before compilation and export"):
            self.attempt(runtime)

    def test_guarded_clean_sources_allow_docs_and_ignored_build_outputs(self):
        (self.repo / "README.md").write_text("edited documentation\n", encoding="utf-8")
        generated = self.repo / "app/android/build/generated.class"
        generated.parent.mkdir()
        generated.write_bytes(b"generated output")
        with self.assertRaises(NativeWouldStart):
            self.attempt()

    def test_new_commit_requires_a_new_runtime_export(self):
        self.source.write_text("val delayMs = 900\n", encoding="utf-8")
        self.git("add", str(self.source))
        self.git("-c", "user.name=Replay test", "-c", "user.email=replay-test@example.invalid",
                 "commit", "-qm", "changed source")
        with self.assertRaisesRegex(ValueError, "checkout differ"):
            self.attempt()


if __name__ == "__main__":
    unittest.main()
