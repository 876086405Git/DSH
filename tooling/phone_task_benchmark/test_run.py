"""Real benchmark controller and report files; explicit fake native/Dart peers."""

import asyncio
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import run


class ScenarioReportTest(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, mode, goal="Synthetic task"):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        out = Path(directory.name) / "results"
        entered = asyncio.Event()
        pending = asyncio.Event()
        completed, peers, logs, closed, guards = [], [], [], [], []
        cancelled = []
        native_report = {"main_script_calls": 1, "fast_http_requests": 1,
                         "main_output_chars": 15, "native_output_chars": 11,
                         "elapsed_ms": 77, "goal_verified": True}
        dart_report = {"requests": [{"observation_chars": 4}], "sends": [{}],
                       "fast_http_requests": 1, "fast_observation_chars": 4}

        class Peer:
            def __init__(self, kind):
                self.kind = kind

            async def request(self, method, arguments=None):
                if self.kind == "dart":
                    if method == "info":
                        return {"goal": goal}
                    if method == "report":
                        return dart_report
                elif method == "operatorReady":
                    return True
                elif method == "mcp":
                    message = json.loads(arguments["line"])
                    reply = {"jsonrpc": "2.0", "id": message["id"], "result": {
                        "isError": False, "content": [{"type": "text", "text": "Completed reply"}]}}
                    completed.append({"request": message, "reply": reply, "think_ms": arguments["think_ms"]})
                    return json.dumps(reply)
                elif method == "next":
                    return None
                elif method == "finish":
                    entered.set()
                    if mode == "timeout":
                        try:
                            await pending.wait()
                        except asyncio.CancelledError:
                            cancelled.append(True)
                            raise
                    if mode == "error":
                        raise RuntimeError("Controlled finish failure")
                    return native_report
                raise AssertionError((self.kind, method))

            async def close(self):
                closed.append(self.kind)

        async def start(command, handler, **kwargs):
            peer = Peer("native" if not peers else "dart")
            peers.append(peer)
            logs.append(kwargs["stderr"])
            if peer.kind == "dart":
                await handler("operatorReady", {"ready": True})
            return peer

        original_wait_for = asyncio.wait_for

        async def controlled_guard(awaitable, timeout):
            if timeout != 90:
                return await original_wait_for(awaitable, timeout)
            guards.append(timeout)
            task = asyncio.create_task(awaitable)
            try:
                # Arm the real outer timeout only after a received MCP reply.
                # This guard protects the test; no host duration is measured.
                await original_wait_for(entered.wait(), 2)
                self.assertEqual(len(completed), 1)
                if mode == "timeout":
                    self.assertFalse(task.done())
                    return await original_wait_for(task, 0)
                return await original_wait_for(task, timeout)
            finally:
                if not task.done():
                    task.cancel()
                    await asyncio.gather(task, return_exceptions=True)

        stdout = io.StringIO()
        argv = ["run.py", "--build", str(out.parent / "unused-build"), "--out", str(out),
                "--scenario", "search-results", "--dart", "unused-dart"]
        with patch.object(run.JsonPeer, "start", side_effect=start), \
                patch.object(run.asyncio, "wait_for", side_effect=controlled_guard), \
                patch.object(sys, "argv", argv), contextlib.redirect_stdout(stdout):
            if mode == "success":
                await run.main()
            else:
                with self.assertRaisesRegex(SystemExit, "Benchmark fixture errors: search-results"):
                    await run.main()

        saved = json.loads((out / "search-results/result.json").read_text(encoding="utf-8"))
        outer = json.loads(stdout.getvalue())
        self.assertEqual(guards, [90])
        self.assertEqual(closed, ["dart", "native"])
        self.assertEqual(len(logs), 2)
        self.assertTrue(all(log.closed for log in logs))
        self.assertEqual(cancelled, [True] if mode == "timeout" else [])
        self.assertEqual(saved.get("main_mcp"), completed)
        self.assertEqual(saved["scenario"], "search-results")
        self.assertNotIn("controller_error", saved)
        if mode != "success":
            for field in ("native", "dart", "counts"):
                self.assertNotIn(field, saved)
        else:
            self.assertEqual(saved["native"], native_report)
            self.assertEqual(saved["dart"], dart_report)
        return saved, outer

    async def test_outer_timeout_keeps_completed_reply_and_propagates_after_cleanup(self):
        saved, outer = await self.exercise("timeout")
        self.assertTrue(saved["fixture_error"].startswith("CancelledError:"))
        self.assertTrue(outer["fixture_error"].startswith("TimeoutError:"))

    async def test_ordinary_error_keeps_completed_reply_and_cleanup(self):
        saved, outer = await self.exercise("error")
        self.assertEqual(saved["fixture_error"], "RuntimeError: Controlled finish failure")
        self.assertEqual(outer["fixture_error"], saved["fixture_error"])

    async def test_complete_success_keeps_peer_counts_and_cleanup(self):
        saved, outer = await self.exercise("success", goal="Read the value shown for 仓格 P.")
        expected = {"main_model_calls": 1, "fast_model_calls": 1, "main_tool_output_chars": 15,
                    "fast_observation_chars": 4, "native_internal_output_chars": 11, "elapsed_ms": 77}
        self.assertEqual(saved["counts"], expected)
        self.assertEqual(outer, {"scenario": "search-results", "goal_verified": True, **expected})
        self.assertNotIn("fixture_error", saved)

    def test_non_ascii_goal_round_trips_under_the_c_locale(self):
        child = subprocess.run(
            [sys.executable, "-X", "utf8=0", "-m", "unittest",
             "test_run.ScenarioReportTest.test_complete_success_keeps_peer_counts_and_cleanup"],
            cwd=Path(__file__).resolve().parent, capture_output=True,
            env={**os.environ, "LC_ALL": "C", "PYTHONCOERCECLOCALE": "0"},
        )
        self.assertEqual(child.returncode, 0, child.stderr.decode("ascii", errors="backslashreplace"))


if __name__ == "__main__":
    unittest.main()
