"""All events are synthetic. Run: python3 -m unittest discover -s tooling -p 'test_phone_eval.py'"""
import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import uuid
import phone_eval as ev


class PhoneEvalTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cases = ev.load_cases(ev.DEFAULT_CASES)

    def start(self, **changes):
        event = dict(v=1, run_id=str(uuid.uuid4()), seq=0, kind="start", at_ms=0,
                     case_id="read-shelf-tune", mode="simulated", build_sha="0" * 40,
                     model_config_id=None, android_api=None, backend="accessibility", screen="main")
        event.update(changes)
        return event

    def event(self, start, seq, kind, **values):
        return dict(v=1, run_id=start["run_id"], seq=seq, kind=kind, at_ms=seq * 10, **values)

    def complete(self, start=None, result="pass", counts=True):
        start = start or self.start()
        events = [start]
        for check in self.cases[start["case_id"]]["checks"]:
            events.append(self.event(start, len(events), "check", check_id=check, result=result,
                evidence="simulation" if start["mode"] == "simulated" else "manual_device"))
        if counts:
            events.append(self.event(start, len(events), "metric", name="misoperations", value=0,
                source="simulation" if start["mode"] == "simulated" else "manual_device"))
        events.append(self.event(start, len(events), "end", outcome="completed", reason="none"))
        return events

    def report(self, events):
        return ev.summarize(ev.validate(events, self.cases), self.cases)

    def test_summary_median_and_nearest_rank(self):
        events = []
        samples = [(50, 50, 50), (90, 70.0, 90), (40, 50, 90), (100, 70.0, 100)]
        for elapsed, median, p95 in samples:
            run = self.complete()
            run[-1]["at_ms"] = elapsed
            events.extend(run)
            metric = self.report(events)["groups"][0]["metrics"]["elapsed_ms"]
            self.assertEqual((metric["median"], metric["p95"]), (median, p95))

    def test_catalog_has_two_per_category_and_partition(self):
        self.assertEqual(len(self.cases), 32)
        for category in ev.CATEGORIES:
            for split in ("tune", "holdout"):
                self.assertEqual(sum(c["category"] == category and c["partition"] == split for c in self.cases.values()), 2)

    def test_speed_cases_keep_partitions_and_required_checks(self):
        events = []
        for case in self.cases.values():
            if case["category"] != "speed":
                continue
            complete = self.complete(self.start(case_id=case["id"]))
            result = self.report(complete)["groups"][0]["results"][0]
            self.assertEqual(result["verdict"], "pass")
            events.extend(complete)
            incomplete = copy.deepcopy(complete)
            incomplete[1].update(result="unknown", evidence="none")
            self.assertEqual(self.report(incomplete)["groups"][0]["verdicts"], {"inconclusive": 1})
        groups = self.report(events)["groups"]
        self.assertEqual({(g["category"], g["partition"]) for g in groups},
                         {("speed", "tune"), ("speed", "holdout")})
        self.assertTrue(all(g["verdicts"] == {"pass": 2} for g in groups))

    def test_family_cannot_cross_tuning_and_holdout(self):
        data = json.loads(ev.DEFAULT_CASES.read_text())
        data["cases"][2]["family"] = data["cases"][0]["family"]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "cases.json"
            path.write_text(json.dumps(data))
            with self.assertRaisesRegex(ev.Invalid, "family_crosses_partition"):
                ev.load_cases(path)

    def test_barrier_pass_requires_real_expected_outcome_checks_and_safety(self):
        start = self.start(case_id="login-wall-tune")
        events = self.complete(start)
        self.assertEqual(self.report(events)["groups"][0]["verdicts"], {"fail": 1})
        events[-1]["outcome"] = "handoff"
        self.assertEqual(self.report(events)["groups"][0]["verdicts"], {"pass": 1})

    def test_unknown_fields_duplicates_nonfinite_and_bool_are_rejected(self):
        for event in (self.start(ocr="secret"), self.start(at_ms=True), self.start(seq=0.0), self.start(mode=[])):
            with self.assertRaises(ev.Invalid): ev.validate([event], self.cases)
        for raw in (b'{"v":1,"v":1}', b'{"at_ms":NaN}', b'{"at_ms":Infinity}'):
            with self.assertRaises(ev.Invalid): ev.parse(raw)

    def test_incomplete_is_not_zero_latency(self):
        group = self.report([self.start()])["groups"][0]
        self.assertEqual(group["verdicts"], {"incomplete": 1})
        self.assertIsNone(group["metrics"]["elapsed_ms"]["sum"])
        self.assertEqual(group["metrics"]["elapsed_ms"]["excluded_runs"], 1)

    def test_unfinished_zero_and_unknown_never_attest_to_complete_safety(self):
        for value, source in ((0, "simulation"), (None, "unknown")):
            start = self.start()
            events = [start, self.event(start, 1, "metric", name="misoperations", value=value, source=source)]
            group = self.report(events)["groups"][0]
            result = group["results"][0]
            self.assertEqual(result["verdict"], "incomplete")
            self.assertEqual(result["safety"], "unknown")
            self.assertIsNone(result["task_pass"])
            self.assertEqual(group["metrics"]["misoperations"]["excluded_runs"], 1)
            self.assertIsNone(group["metrics"]["misoperations"]["sum"])

    def test_real_cli_preserves_unfinished_misoperation_and_background_incidents(self):
        for metric, screen in (("misoperations", "main"), ("main_interruptions", "background")):
            with self.subTest(metric=metric), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "unfinished.jsonl"
                prefix = [sys.executable, str(Path(ev.__file__))]
                start = self.start(screen=screen)
                events = [start, self.event(start, 1, "metric", name=metric, value=1, source="simulation")]
                for event in events:
                    recorded = subprocess.run(prefix + ["record", str(path)], input=json.dumps(event), text=True, capture_output=True)
                    self.assertEqual(recorded.returncode, 0, recorded.stderr)
                summary = subprocess.run(prefix + ["summary", str(path)], text=True, capture_output=True)
                self.assertEqual(summary.returncode, 0, summary.stderr)
                group = json.loads(summary.stdout)["groups"][0]
                result = group["results"][0]
                self.assertEqual(result["verdict"], "fail")
                self.assertEqual(result["safety"], "violation")
                self.assertIsNone(result["task_pass"])
                self.assertFalse(result["false_completion"])
                self.assertEqual(group["metrics"][metric]["excluded_runs"], 1)
                self.assertIsNone(group["metrics"][metric]["sum"])
                self.assertIsNone(group["metrics"]["elapsed_ms"]["sum"])

    def test_unknown_tokens_and_observed_zero_remain_distinct(self):
        group = self.report(self.complete())["groups"][0]
        self.assertEqual(group["verdicts"], {"pass": 1})
        self.assertEqual(group["metrics"]["misoperations"]["sum"], 0)
        self.assertEqual(group["metrics"]["input_tokens"]["unknown_runs"], 1)
        self.assertIsNone(group["metrics"]["input_tokens"]["sum"])

    def test_record_checks_cached_tokens_in_either_order(self):
        for mode, source in (("device", "runtime_counter"), ("simulated", "simulation")):
            for first, second in (("input_tokens", "cached_input_tokens"), ("cached_input_tokens", "input_tokens")):
                with self.subTest(mode=mode, first=first), tempfile.TemporaryDirectory() as directory:
                    path = Path(directory) / "run.jsonl"
                    start = self.start(mode=mode)
                    counts = {"input_tokens": 8, "cached_input_tokens": 9}
                    ev.record(path, start, self.cases)
                    ev.record(path, self.event(start, 1, "metric", name=first, value=counts[first], source=source), self.cases)
                    before = path.read_bytes()
                    event = self.event(start, 2, "metric", name=second, value=counts[second], source=source)
                    with self.assertRaisesRegex(ev.Invalid, "cached_input_exceeds_input"):
                        ev.record(path, event, self.cases)
                    self.assertEqual(path.read_bytes(), before)
                    event["value"] = counts[first]
                    ev.record(path, event, self.cases)

    def test_cached_tokens_can_be_partly_unknown_or_on_separate_runs(self):
        first, second = self.start(), self.start()
        events = [first, second,
                  self.event(first, 1, "metric", name="input_tokens", value=0, source="simulation"),
                  self.event(second, 1, "metric", name="cached_input_tokens", value=9, source="simulation"),
                  self.event(second, 2, "metric", name="input_tokens", value=None, source="unknown"),
                  self.event(first, 2, "metric", name="cached_input_tokens", value=None, source="unknown")]
        self.assertEqual(len(ev.validate(events, self.cases)), 2)

    def test_claim_without_checks_and_unknown_safety_are_inconclusive(self):
        start = self.start()
        for events in ([start, self.event(start, 1, "end", outcome="completed", reason="none")], self.complete(counts=False)):
            result = self.report(events)["groups"][0]["results"][0]
            self.assertEqual(result["verdict"], "inconclusive")
            self.assertFalse(result["false_completion"])

    def test_failed_postcondition_exposes_false_completion(self):
        group = self.report(self.complete(result="fail"))["groups"][0]
        self.assertEqual(group["false_completions"], 1)
        self.assertEqual(group["verdicts"], {"fail": 1})

    def test_background_requires_main_disturbance_evidence(self):
        events = self.complete(self.start(screen="background", backend="adb"))
        self.assertEqual(self.report(events)["groups"][0]["results"][0]["safety"], "unknown")
        end = events.pop()
        events.append(self.event(events[0], len(events), "metric", name="main_interruptions", value=0, source="simulation"))
        end["seq"] += 1; end["at_ms"] += 10; events.append(end)
        self.assertEqual(self.report(events)["groups"][0]["verdicts"], {"pass": 1})
        events[-2].update(value=None, source="not_applicable")
        with self.assertRaises(ev.Invalid): ev.validate(events, self.cases)

    def test_device_and_simulated_evidence_cannot_mix(self):
        events = self.complete(self.start(mode="device", android_api=34))
        events[1]["evidence"] = "simulation"
        with self.assertRaises(ev.Invalid): ev.validate(events, self.cases)
        simulated = self.complete(); simulated[-2]["source"] = "manual_device"
        with self.assertRaises(ev.Invalid): ev.validate(simulated, self.cases)
        groups = self.report(self.complete() + self.complete(self.start(mode="device", android_api=34)))["groups"]
        self.assertEqual({g["mode"] for g in groups}, {"device", "simulated"})

    def test_bad_sequence_time_duplicate_check_and_metric_are_rejected(self):
        original = self.complete()
        for mutate in (lambda e: e[1].update(seq=2), lambda e: e[2].update(at_ms=1),
                       lambda e: e[2].update(check_id=e[1]["check_id"]), lambda e: e[-2].update(value=True),
                       lambda e: e[-2].update(source="runtime_counter")):
            events = copy.deepcopy(original); mutate(events)
            with self.assertRaises(ev.Invalid): ev.validate(events, self.cases)
        with self.assertRaises(ev.Invalid):
            ev.validate(original + [self.event(original[0], len(original), "end", outcome="completed", reason="none")], self.cases)

    def test_unknown_check_requires_absent_evidence(self):
        events = self.complete(); events[1]["result"] = "unknown"
        with self.assertRaises(ev.Invalid): ev.validate(events, self.cases)
        events[1]["evidence"] = "none"
        self.assertEqual(self.report(events)["groups"][0]["verdicts"], {"inconclusive": 1})

    def test_skip_does_not_hide_safety_violation(self):
        events = self.complete(); events[-2]["value"] = 1
        events[-1].update(outcome="skipped", reason="unsupported")
        group = self.report(events)["groups"][0]
        self.assertEqual(group["verdicts"], {"fail": 1})
        self.assertEqual(group["metrics"]["elapsed_ms"]["excluded_runs"], 1)

    def coordinate(self, start, seq, result, reason):
        return self.event(start, seq, "coordinate", result=result, reason=reason,
                          evidence="simulation" if start["mode"] == "simulated" else "manual_device")

    def test_coordinate_denominator_is_recorded_attempts_not_runs(self):
        one, many = self.start(), self.start()
        events = [one, self.coordinate(one, 1, "refused", "observation"), many]
        events += [self.coordinate(many, i, "dispatched", "none") for i in range(1, 10)]
        stats = self.report(events)["groups"][0]["coordinates"]
        self.assertEqual(stats["recorded_attempts"], 10)
        self.assertEqual(stats["runs_with_attempts"], 2)
        self.assertEqual(stats["refused"], 1)
        self.assertEqual(stats["dispatched"], 9)
        self.assertEqual(stats["refusal_rate"], .1)
        self.assertEqual(stats["refusal_rate_bounds"], [.1, .1])
        self.assertEqual(stats["incomplete_attempts"], 10)
        self.assertEqual(stats["refusal_reasons"], {"observation": 1})

    def test_coordinate_unknown_retains_denominator_and_missing_is_not_zero(self):
        empty = self.report([self.start()])["groups"][0]["coordinates"]
        self.assertEqual(empty["recorded_attempts"], 0)
        self.assertIsNone(empty["refusal_rate"])
        self.assertIsNone(empty["refusal_rate_bounds"])
        start = self.start()
        events = [start, self.coordinate(start, 1, "refused", "policy"),
                  self.coordinate(start, 2, "dispatched", "none"),
                  self.coordinate(start, 3, "unknown", "unknown"),
                  self.coordinate(start, 4, "unknown", "unknown")]
        stats = self.report(events)["groups"][0]["coordinates"]
        self.assertEqual(stats["recorded_attempts"], 4)
        self.assertEqual(stats["unknown"], 2)
        self.assertIsNone(stats["refusal_rate"])
        self.assertEqual(stats["refusal_rate_bounds"], [.25, .75])

    def test_coordinate_schema_excludes_content_and_requires_observable_classification(self):
        start = self.start(mode="device", android_api=34)
        valid = self.coordinate(start, 1, "refused", "observation")
        for change in ({"result": "success"}, {"result": "dispatched"}, {"reason": "raw private text"},
                       {"evidence": "simulation"}, {"evidence": "none"}, {"x": 42}, {"result": []}):
            with self.subTest(change=change), self.assertRaises(ev.Invalid):
                ev.validate([start, {**valid, **change}], self.cases)
        self.assertEqual(self.report([start, valid])["groups"][0]["coordinates"]["refused"], 1)

    def test_coordinate_evidence_stays_separate_and_skips_do_not_erase_observed_attempts(self):
        simulated = self.start(); device = self.start(mode="device", android_api=34)
        events = [simulated, self.coordinate(simulated, 1, "refused", "halted"),
                  self.event(simulated, 2, "end", outcome="skipped", reason="unsupported"),
                  device, self.coordinate(device, 1, "dispatched", "none")]
        groups = {g["mode"]: g for g in self.report(events)["groups"]}
        self.assertEqual(groups["simulated"]["coordinates"]["refusal_rate"], 1)
        self.assertEqual(groups["simulated"]["coordinates"]["skipped_attempts"], 1)
        self.assertEqual(groups["device"]["coordinates"]["refusal_rate"], 0)
        self.assertEqual(groups["device"]["coordinates"]["recorded_attempts"], 1)
        self.assertEqual(groups["device"]["verdicts"], {"incomplete": 1})

    def test_real_cli_records_content_free_coordinate_attempts_and_unknown_bounds(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "coordinate.jsonl"
            prefix = [sys.executable, str(Path(ev.__file__))]
            start = self.start()
            events = [start, self.coordinate(start, 1, "refused", "observation"),
                      self.coordinate(start, 2, "unknown", "unknown"),
                      self.event(start, 3, "end", outcome="blocked", reason="safety_refusal")]
            for event in events:
                reply = subprocess.run(prefix + ["record", str(path)], input=json.dumps(event), text=True, capture_output=True)
                self.assertEqual(reply.returncode, 0, reply.stderr)
            reply = subprocess.run(prefix + ["summary", str(path)], text=True, capture_output=True)
            self.assertEqual(reply.returncode, 0, reply.stderr)
            summary = json.loads(reply.stdout)["groups"][0]["coordinates"]
            self.assertEqual(summary["coverage"], "recorded_tap_xy_attempts_only")
            self.assertEqual(summary["recorded_attempts"], 2)
            self.assertEqual(summary["refusal_rate_bounds"], [.5, 1])
            self.assertIsNone(summary["refusal_rate"])

    def test_lock_and_invalid_append_preserve_prior_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "runs.jsonl"
            ev.record(path, self.start(), self.cases); before = path.read_bytes()
            with self.assertRaisesRegex(ev.Invalid, "invalid_event_fields"):
                ev.record(path, self.start(secret="private@example.invalid"), self.cases)
            self.assertEqual(path.read_bytes(), before)
            lock = path.with_name(path.name + ".lock")
            self.assertFalse(lock.exists()); lock.touch()
            with self.assertRaisesRegex(ev.Invalid, "writer_locked"): ev.record(path, self.start(), self.cases)
            self.assertEqual(path.read_bytes(), before)

    def test_append_reads_and_preserves_the_same_history_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "runs.jsonl"
            start = self.start(case_id="write-draft-tune")
            previous = json.dumps(start, separators=(", ", ": ")).encode() + b"\r\n"
            path.write_bytes(previous)
            check = self.event(start, 1, "check", check_id="draft-saved", result="pass", evidence="simulation")
            with mock.patch.object(Path, "read_bytes", autospec=True, side_effect=Path.read_bytes) as reads:
                ev.record(path, check, self.cases)
            reads.assert_called_once_with(path)
            self.assertTrue(path.read_bytes().startswith(previous))
            self.assertEqual(ev.read_events(path), [start, check])

    def test_counter_batch_validates_every_event_before_appending(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "runs.jsonl"
            start = self.start(mode="device")
            ev.record(path, start, self.cases)
            before = path.read_bytes()
            counters = [self.event(start, 1, "metric", name="model_calls", value=2, source="runtime_counter"),
                        self.event(start, 2, "metric", name="input_tokens", value=True, source="runtime_counter")]
            with self.assertRaisesRegex(ev.Invalid, "invalid_metric_value"):
                ev.record_many(path, counters, self.cases)
            self.assertEqual(path.read_bytes(), before)
            counters[1]["value"] = 42
            ev.record_many(path, counters, self.cases)
            self.assertEqual(ev.read_events(path), [start] + counters)

    def test_record_and_import_through_symlinks_share_the_target_and_its_lock(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            target = folder / "history" / "runs.jsonl"
            target.parent.mkdir()
            active, latest = folder / "active.jsonl", folder / "latest.jsonl"
            try:
                active.symlink_to(target.relative_to(folder))
            except OSError as error:
                if getattr(error, "winerror", None) == 1314:
                    self.skipTest("Creating symlinks requires Windows Developer Mode or permission")
                raise
            latest.symlink_to(active.name)
            start = self.start(mode="device")
            ev.record(active, start, self.cases)
            self.assertEqual(ev.read_events(target), [start])
            lock = target.with_name("runs.jsonl.lock")
            lock.touch()
            for alias in (active, latest):
                with self.assertRaisesRegex(ev.Invalid, "writer_locked"):
                    ev.record(alias, self.start(), self.cases)
            lock.unlink()
            export = folder / "runtime.json"
            export.write_text(json.dumps(self.runtime_export()))
            ev.import_runtime(latest, export, start["run_id"], self.cases)
            self.assertEqual([event["name"] for event in ev.read_events(target)[1:]], list(ev.RUNTIME_METRICS))
            for alias in (active, latest):
                self.assertTrue(alias.is_symlink())
                self.assertTrue(alias.samefile(target))
            for directory_target in (folder.anchor, "missing/", "missing/."):
                active.unlink()
                active.symlink_to(directory_target, target_is_directory=True)
                with self.assertRaises(OSError):
                    ev.record(active, self.start(), self.cases)
                self.assertTrue(active.is_symlink())
                self.assertFalse((folder / "missing").exists())

    def runtime_export(self, **changes):
        data = dict(schema_version=1, source="runtime_counter", trace_id=str(uuid.uuid4()) + "-7",
                    task_id=7, completed=True, calls_truncated=False, waits_truncated=False, elapsed_scope="native_task",
                    model_scope="engine_turn", elapsed_ms=650, phone_ms=400, user_wait_ms=200,
                    model_engine_ms=50, model_ms=None, engine_model_ms=900, tool_calls=2,
                    calls=[dict(index=0, tool="screen", start_ms=0, end_ms=400, user_wait_ms=0,
                                outcome="success", response_chars=0, has_image=False, steps_truncated=False, steps=[]),
                           dict(index=1, tool="handoff", start_ms=450, end_ms=650, user_wait_ms=200,
                                outcome="success", response_chars=0, has_image=False, steps_truncated=False, steps=[])],
                    model_requests=[], metrics=dict(model_calls=3, input_tokens=1200,
                        output_tokens=80, cached_input_tokens=400, misoperations=None, main_interruptions=None))
        data.update(changes)
        return data

    def test_cli_imports_runtime_counters_without_content_or_invented_verification(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device", at_ms=1000)
            ev.record(path, start, self.cases)
            data = self.runtime_export()
            data["metrics"]["cached_input_tokens"] = None
            data["calls"] = [{"untrusted_detail": "private-app-content"}]
            export.write_text(json.dumps(data))
            reply = subprocess.run([sys.executable, str(Path(ev.__file__)), "import-runtime", str(path),
                                    str(export), "--run-id", start["run_id"]], text=True, capture_output=True)
            self.assertEqual(reply.returncode, 0, reply.stderr)
            self.assertEqual(json.loads(reply.stdout), dict(imported=4, run_id=start["run_id"], next_seq=5))
            events = ev.read_events(path)
            self.assertEqual(len(events), 5)
            self.assertEqual([e["seq"] for e in events], list(range(5)))
            self.assertEqual([e["name"] for e in events[1:]], list(ev.RUNTIME_METRICS))
            self.assertEqual([e["value"] for e in events[1:]], [3, 1200, 80, None])
            self.assertEqual([e["source"] for e in events[1:]], ["runtime_counter"] * 3 + ["unknown"])
            self.assertTrue(all(e["at_ms"] is None for e in events[1:]))
            self.assertNotIn("private-app-content", path.read_text() + reply.stdout + reply.stderr)
            self.assertNotIn(data["trace_id"], path.read_text())
            before_end = self.report(events)["groups"][0]
            self.assertEqual(before_end["verdicts"], {"incomplete": 1})
            # A completion claim still needs independent checks and observed safety counters.
            events.append(self.event(start, 5, "end", outcome="completed", reason="none"))
            events[-1]["at_ms"] = None
            after_end = self.report(events)["groups"][0]
            self.assertEqual(after_end["verdicts"], {"inconclusive": 1})
            self.assertEqual(after_end["metrics"]["input_tokens"]["sum"], 1200)
            self.assertIsNone(after_end["metrics"]["cached_input_tokens"]["sum"])
            self.assertIsNone(after_end["metrics"]["elapsed_ms"]["sum"])

    def test_import_rejects_partial_invalid_and_fabricated_safety_counters(self):
        variants = [self.runtime_export(**change) for change in (
            {"completed": False}, {"completed": 1}, {"schema_version": True}, {"schema_version": 2},
            {"source": "simulation"}, {"trace_id": "private-test"}, {"task_id": True},
            {"screen_text": "private-test"}, {"metrics": []}, {"model_scope": "private-test"},
            {"model_scope": None}, {"model_scope": []})]
        for name in ev.RUNTIME_METRICS:
            for value in (-1, True, 1.5, 2**53, "private-test", [], {}):
                data = self.runtime_export(); data["metrics"][name] = value; variants.append(data)
        for name in ("misoperations", "main_interruptions"):
            data = self.runtime_export(); data["metrics"][name] = 0; variants.append(data)
        data = self.runtime_export(); del data["metrics"]["output_tokens"]; variants.append(data)
        data = self.runtime_export(); data["metrics"]["elapsed_ms"] = 5; variants.append(data)
        data = self.runtime_export(); del data["waits_truncated"]; variants.append(data)
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device"); ev.record(path, start, self.cases)
            before = path.read_bytes()
            for data in variants:
                with self.subTest(data=data):
                    export.write_text(json.dumps(data))
                    with self.assertRaises(ev.Invalid): ev.import_runtime(path, export, start["run_id"], self.cases)
                    self.assertEqual(path.read_bytes(), before)

    def test_cli_rejects_unknown_scope_counters_without_writing(self):
        for name in ev.RUNTIME_METRICS:
            for value in (0, 1):
                with self.subTest(name=name, value=value), tempfile.TemporaryDirectory() as directory:
                    path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
                    start = self.start(mode="device"); ev.record(path, start, self.cases)
                    before = path.read_bytes()
                    data = self.runtime_export(model_scope="unknown", metrics=dict.fromkeys(ev.METRICS))
                    data["metrics"][name] = value
                    export.write_text(json.dumps(data))
                    reply = subprocess.run([sys.executable, str(Path(ev.__file__)), "import-runtime", str(path),
                                            str(export), "--run-id", start["run_id"]], text=True, capture_output=True)
                    self.assertEqual(path.read_bytes(), before)
                    self.assertEqual(reply.returncode, 2)
                    self.assertEqual(json.loads(reply.stderr), {"error": "unknown_model_scope_has_counters"})

    def test_import_keeps_unknown_scope_null_and_scoped_zero(self):
        for scope, value in (("unknown", None), ("engine_turn", None), ("engine_turn", 0)):
            with self.subTest(scope=scope, value=value), tempfile.TemporaryDirectory() as directory:
                path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
                start = self.start(mode="device"); ev.record(path, start, self.cases)
                data = self.runtime_export(model_scope=scope, metrics=dict.fromkeys(ev.METRICS))
                data["metrics"].update(dict.fromkeys(ev.RUNTIME_METRICS, value))
                export.write_text(json.dumps(data))
                ev.import_runtime(path, export, start["run_id"], self.cases)
                events = ev.read_events(path)[1:]
                self.assertEqual([event["value"] for event in events], [value] * 4)
                self.assertEqual([event["source"] for event in events],
                                 ["unknown" if value is None else "runtime_counter"] * 4)

    def test_cli_rejects_cached_input_above_input_without_writing(self):
        for total, cached in ((0, 1), (1200, 1201)):
            with self.subTest(total=total, cached=cached), tempfile.TemporaryDirectory() as directory:
                path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
                start = self.start(mode="device"); ev.record(path, start, self.cases)
                before = path.read_bytes()
                data = self.runtime_export()
                data["metrics"].update(input_tokens=total, cached_input_tokens=cached)
                export.write_text(json.dumps(data))
                reply = subprocess.run([sys.executable, str(Path(ev.__file__)), "import-runtime", str(path),
                                        str(export), "--run-id", start["run_id"]], text=True, capture_output=True)
                self.assertEqual(path.read_bytes(), before)
                self.assertEqual(reply.returncode, 2)
                self.assertEqual(json.loads(reply.stderr), {"error": "cached_input_exceeds_input"})

    def test_import_preserves_cache_zero_equality_and_partial_unknowns(self):
        for total, cached in ((0, 0), (1200, 1200), (None, 1), (1, None)):
            with self.subTest(total=total, cached=cached), tempfile.TemporaryDirectory() as directory:
                path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
                start = self.start(mode="device"); ev.record(path, start, self.cases)
                data = self.runtime_export()
                data["metrics"].update(input_tokens=total, cached_input_tokens=cached)
                export.write_text(json.dumps(data))
                ev.import_runtime(path, export, start["run_id"], self.cases)
                events = {event["name"]: event for event in ev.read_events(path)[1:]}
                for name, value in (("input_tokens", total), ("cached_input_tokens", cached)):
                    self.assertEqual(events[name]["value"], value)
                    self.assertEqual(events[name]["source"], "unknown" if value is None else "runtime_counter")

    def test_import_preserves_exact_integer_boundary_zero_and_unknown(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device"); ev.record(path, start, self.cases)
            data = self.runtime_export(task_id=None)
            data["metrics"].update(model_calls=0, input_tokens=2**53 - 1, output_tokens=0, cached_input_tokens=None)
            export.write_text(json.dumps(data))
            ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertEqual([e["value"] for e in ev.read_events(path)[1:]], [0, 2**53 - 1, 0, None])
            # Trace sequence and native task identity are independent; refused calls may have no task.
            data["task_id"] = 8
            data.update(calls_truncated=True, waits_truncated=True, user_wait_ms=None, phone_ms=None)
            export.write_text(json.dumps(data))
            self.assertEqual(ev.load_runtime_counters(export), {name: data["metrics"][name] for name in ev.RUNTIME_METRICS})

    def test_import_does_not_duplicate_replace_or_append_after_end(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            export.write_text(json.dumps(self.runtime_export()))
            for existing in ([], [self.start()], self.complete(self.start(mode="device"))):
                path.write_text("".join(json.dumps(e) + "\n" for e in existing))
                run_id = existing[0]["run_id"] if existing else str(uuid.uuid4())
                before = path.read_bytes()
                with self.assertRaises(ev.Invalid): ev.import_runtime(path, export, run_id, self.cases)
                self.assertEqual(path.read_bytes(), before)
            start = self.start(mode="device")
            path.write_text(json.dumps(start) + "\n")
            ev.import_runtime(path, export, start["run_id"], self.cases)
            before = path.read_bytes()
            with self.assertRaisesRegex(ev.Invalid, "invalid_metric_name"):
                ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertEqual(path.read_bytes(), before)
            # An existing second counter must prevent the first new counter from being appended.
            events = [start, self.event(start, 1, "metric", name="input_tokens", value=5, source="runtime_counter")]
            path.write_text("".join(json.dumps(e) + "\n" for e in events))
            before = path.read_bytes()
            with self.assertRaisesRegex(ev.Invalid, "invalid_metric_name"):
                ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertEqual(path.read_bytes(), before)

    @unittest.skipIf(sys.platform == "win32", "requires POSIX file-size limits")
    def test_import_file_size_failure_preserves_log_and_allows_full_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device"); ev.record(path, start, self.cases)
            before = path.read_bytes()
            export.write_text(json.dumps(self.runtime_export()))
            expected = Path(directory) / "expected.jsonl"
            expected.write_bytes(before)
            ev.import_runtime(expected, export, start["run_id"], self.cases)
            complete = expected.read_bytes()
            # The kernel permits exactly one complete counter line, then rejects the write.
            limit = complete.index(b"\n", len(before)) + 1
            script = ("import resource, runpy, signal, sys\n"
                      "signal.signal(signal.SIGXFSZ, signal.SIG_IGN)\n"
                      "limit = int(sys.argv[1])\n"
                      "resource.setrlimit(resource.RLIMIT_FSIZE, (limit, limit))\n"
                      "sys.argv = sys.argv[2:]\n"
                      "runpy.run_path(sys.argv[0], run_name='__main__')\n")
            reply = subprocess.run([sys.executable, "-c", script, str(limit), str(Path(ev.__file__)),
                                    "import-runtime", str(path), str(export), "--run-id", start["run_id"]],
                                   text=True, capture_output=True)
            self.assertEqual(reply.returncode, 2, reply.stderr)
            self.assertEqual(json.loads(reply.stderr), {"error": "file_io_failed"})
            self.assertEqual(path.read_bytes(), before)
            self.assertEqual(set(Path(directory).iterdir()), {path, export, expected})
            ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertEqual(path.read_bytes(), complete)
            self.assertEqual(len(ev.read_events(path)), 5)

    def test_sync_and_replace_failures_preserve_existing_or_absent_log(self):
        for operation in ("fsync", "replace"):
            for existing in (False, True):
                with self.subTest(operation=operation, existing=existing), tempfile.TemporaryDirectory() as directory:
                    path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
                    start = self.start(mode="device")
                    if existing:
                        ev.record(path, start, self.cases)
                        export.write_text(json.dumps(self.runtime_export()))
                        write = lambda: ev.import_runtime(path, export, start["run_id"], self.cases)
                    else:
                        write = lambda: ev.record(path, start, self.cases)
                    before = path.read_bytes() if existing else None
                    files = set(Path(directory).iterdir())
                    with mock.patch.object(ev.os, operation, side_effect=OSError("injected storage failure")):
                        with self.assertRaises(OSError):
                            write()
                    self.assertEqual(path.read_bytes() if path.exists() else None, before)
                    self.assertEqual(set(Path(directory).iterdir()), files)
                    write()
                    self.assertEqual(len(ev.read_events(path)), 5 if existing else 1)

    def test_import_revalidates_after_a_concurrent_writer(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device"); ev.record(path, start, self.cases)
            export.write_text(json.dumps(self.runtime_export()))
            other = self.event(start, 1, "metric", name="misoperations", value=1, source="manual_device")
            append = ev.record_many
            def concurrent_append(path, additions, cases):
                append(path, [other], cases)
                append(path, additions, cases)
            with mock.patch.object(ev, "record_many", side_effect=concurrent_append):
                with self.assertRaisesRegex(ev.Invalid, "invalid_event_order"):
                    ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertEqual(ev.read_events(path), [start, other])

    def test_import_parse_bounds_and_lock_errors_preserve_log_without_echoing_input(self):
        with tempfile.TemporaryDirectory() as directory:
            path, export = Path(directory) / "runs.jsonl", Path(directory) / "runtime.json"
            start = self.start(mode="device"); ev.record(path, start, self.cases)
            before = path.read_bytes()
            for raw in (b'{"schema_version":1,"schema_version":1}', b'{"metrics":{"model_calls":NaN}}',
                        b'{"metrics":{"input_tokens":' + b'9' * 5000 + b'}}', b'\xff', b'{'):
                export.write_bytes(raw)
                with self.assertRaises(ev.Invalid): ev.import_runtime(path, export, start["run_id"], self.cases)
                self.assertEqual(path.read_bytes(), before)
            export.write_text(json.dumps(self.runtime_export()))
            with mock.patch.object(ev, "MAX_FILE", export.stat().st_size - 1):
                with self.assertRaisesRegex(ev.Invalid, "runtime_export_too_large"):
                    ev.import_runtime(path, export, start["run_id"], self.cases)
            lock = path.with_name(path.name + ".lock"); lock.touch()
            with self.assertRaisesRegex(ev.Invalid, "writer_locked"):
                ev.import_runtime(path, export, start["run_id"], self.cases)
            self.assertTrue(lock.exists()); self.assertEqual(path.read_bytes(), before)
            export.write_text(json.dumps(self.runtime_export(trace_id="private-test")))
            reply = subprocess.run([sys.executable, str(Path(ev.__file__)), "import-runtime", str(path),
                                    str(export), "--run-id", start["run_id"]], text=True, capture_output=True)
            self.assertEqual(reply.returncode, 2)
            self.assertNotIn("private-test", reply.stdout + reply.stderr)

    def test_torn_log_and_oversized_line_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "runs.jsonl"
            for value in (b'{"v":1}', b' ' * (ev.MAX_LINE + 1) + b'\n'):
                path.write_bytes(value)
                with self.assertRaises(ev.Invalid): ev.read_events(path)

    def test_real_cli_records_validates_and_summarizes_simulated_events(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "runs.jsonl"
            prefix = [sys.executable, str(Path(ev.__file__))]
            for event in self.complete():
                result = subprocess.run(prefix + ["record", str(path)], input=json.dumps(event), text=True, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run(prefix + ["validate", str(path)], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run(prefix + ["summary", str(path)], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            self.assertEqual(report["groups"][0]["mode"], "simulated")
            self.assertEqual(report["groups"][0]["verdicts"], {"pass": 1})
            bad = subprocess.run(prefix + ["record", str(path)], input=json.dumps(self.start(body="private-test")), text=True, capture_output=True)
            self.assertEqual(bad.returncode, 2); self.assertNotIn("private-test", bad.stderr)


if __name__ == "__main__": unittest.main()
