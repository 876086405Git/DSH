#!/usr/bin/env python3
"""Run scripted main requests through MCP/task and the production Dart operator."""

import argparse
import asyncio
import csv
import hashlib
import json
from pathlib import Path

from rpc import JsonPeer


def native_command(args):
    """Use Gradle's real Test classpath when supplied; otherwise use the standalone jar."""
    if args.native_classpath is None:
        return [args.java or "java", "-Xmx192m", "-cp", str(args.build / "benchmark.jar")]
    runtime = json.loads(args.native_classpath.read_text())
    if runtime.get("schema_version") != 1 or runtime.get("task_path") != ":app:testArm64DebugUnitTest":
        raise ValueError("Expected the Android arm64 unit-test runtime metadata")
    if not isinstance(runtime.get("classpath"), str) or not runtime["classpath"]:
        raise ValueError("Missing Gradle Test classpath")
    return [args.java or runtime["java_executable"], "-Xmx192m", "-cp", runtime["classpath"]]


async def scenario_run(scenario, args):
    ready = asyncio.Event()
    native = dart = None
    records = []
    folder = args.out / scenario
    folder.mkdir(parents=True, exist_ok=False)
    native_log = (folder / "native.stderr").open("w")
    dart_log = (folder / "dart.stderr").open("w")

    async def from_native(method, arguments):
        return await dart.request(method, arguments)

    async def from_dart(method, arguments):
        result = await native.request(method, arguments)
        if method == "operatorReady" and not (arguments or {}).get("ready") is False:
            ready.set()
        return result

    main_sequence = 0

    async def mcp(tool, arguments, think_ms=200):
        nonlocal main_sequence
        main_sequence += 1
        if args.main_delay_ms is not None:
            think_ms = args.main_delay_ms
        message = {
            "jsonrpc": "2.0", "id": main_sequence, "method": "tools/call",
            "params": {"name": tool, "arguments": arguments, "_meta": {
                "dsh-go/phone-caller": {"v": 1, "sessionId": "benchmark/" + scenario,
                    "runId": "task-route", "callId": "main/" + str(main_sequence), "runLifecycle": 1},
            }},
        }
        line = json.dumps(message, ensure_ascii=False, separators=(",", ":"))
        reply = await native.request("mcp", {"line": line, "think_ms": think_ms})
        records.append({"request": message, "reply": json.loads(reply) if reply else None, "think_ms": think_ms})
        return records[-1]["reply"]

    report = {"scenario": scenario, "main_count_scope": "scripted_requests_not_provider_posts",
              "fast_count_scope": "production_http_client_send", "device": "scripted_fixture",
              "flutter_codec": "NOT_RUN", "engine_socket": "NOT_RUN",
              "control": "persistent_loading" if args.hold_loading else "original_scenario",
              "model_delay": {"mode": "legacy" if args.main_delay_ms is None else "uniform",
                              "main_ms": args.main_delay_ms, "fast_ms": args.fast_delay_ms}}
    if args.native_classpath is not None:
        runtime_bytes = args.native_classpath.read_bytes()
        runtime = json.loads(runtime_bytes)
        report["native_runtime"] = {key: runtime[key] for key in ("source_head", "source_tree", "task_path")}
        report["native_runtime"]["metadata_sha256"] = hashlib.sha256(runtime_bytes).hexdigest()
    try:
        native = await JsonPeer.start([
            *native_command(args),
            "io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneTaskBenchmarkPeer", scenario,
            *(["--hold-loading"] if args.hold_loading else []),
        ], from_native, stderr=native_log)
        dart = await JsonPeer.start([
            args.dart, str(args.build / "worker.dill"), scenario,
            *([] if args.fast_delay_ms is None else [str(args.fast_delay_ms)]),
        ], from_dart, stderr=dart_log)
        await asyncio.wait_for(ready.wait(), 15)
        info = await dart.request("info")
        goal = info["goal"]
        # The real task API has no screen argument. Establish the background
        # observation through its public tool, and account for that main request.
        if scenario in ("background-read", "background-collect-one"):
            await mcp("screen", {"background": True, "image": False})
        await mcp("task", {"goal": goal})
        # Only the original explicit recovery operations may follow a handoff.
        # A failed or uncertain write is never replayed by this controller.
        for _ in range(4):
            try:
                next_step = await native.request("next")
            except Exception as error:
                # Preserve the real task result and both peers' measurements
                # even when the main model cannot resolve a later fallback.
                report["controller_error"] = f"{type(error).__name__}: {error}"
                break
            if next_step is None:
                break
            tool = next_step["tool"]
            if tool == "handoff":
                reply = await mcp(tool, next_step["arguments"], next_step["think_ms"])
                result = reply.get("result", {})
                previous = {
                    "tool": "handoff",
                    "is_error": result.get("isError") is not False,
                    "text": "\n".join(item["text"] for item in result.get("content", []) if item.get("type") == "text"),
                }
                if previous["is_error"]:
                    break
                hint = json.dumps({"previous_tool_result": previous}, ensure_ascii=False, separators=(",", ":"))
                await mcp("task", {"goal": goal, "hint": hint})
            elif tool == "screen" or (tool == "collect" and scenario == "collect-until"):
                await mcp(tool, next_step["arguments"], next_step["think_ms"])
            else:
                report["remaining_original_tool"] = tool
                break
        report["native"] = await native.request("finish")
        report["dart"] = await dart.request("report")
        report["main_mcp"] = records
        assert report["native"]["main_script_calls"] == len(records)
        assert report["native"]["fast_http_requests"] == len(report["dart"]["requests"])
        report["counts"] = {
            "main_model_calls": len(records),
            "fast_model_calls": report["dart"]["fast_http_requests"],
            "main_tool_output_chars": report["native"]["main_output_chars"],
            "fast_observation_chars": report["dart"]["fast_observation_chars"],
            "native_internal_output_chars": report["native"]["native_output_chars"],
            "elapsed_ms": report["native"]["elapsed_ms"],
        }
    except (Exception, asyncio.CancelledError) as error:
        report["fixture_error"] = f"{type(error).__name__}: {error}"
        report["main_mcp"] = records
        raise
    finally:
        try:
            (folder / "result.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        finally:
            try:
                if dart is not None:
                    await dart.close()
            finally:
                try:
                    if native is not None:
                        await native.close()
                finally:
                    try:
                        native_log.close()
                    finally:
                        dart_log.close()
    return report


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--scenario", action="append", default=[])
    parser.add_argument("--baseline", type=Path, help="Use every scenario key from a baseline TSV")
    parser.add_argument("--java", help="Defaults to the Gradle Java launcher, or java for standalone builds")
    parser.add_argument("--native-classpath", type=Path, help="JSON exported by ci-runtime.init.gradle")
    parser.add_argument("--main-delay-ms", type=int, help="Override every scripted main request, including recovery")
    parser.add_argument("--fast-delay-ms", type=int, help="Override every actual fast HTTP request")
    parser.add_argument("--dart", default="dart")
    parser.add_argument("--hold-loading", action="store_true", help="Negative control for slow-navigation only")
    args = parser.parse_args()
    args.build = args.build.resolve()
    args.out = args.out.resolve()
    if (args.main_delay_ms is None) != (args.fast_delay_ms is None):
        parser.error("Provide both model delay overrides or neither")
    if any(value is not None and value < 0 for value in (args.main_delay_ms, args.fast_delay_ms)):
        parser.error("Model delays must be nonnegative")
    if args.native_classpath is not None:
        args.native_classpath = args.native_classpath.resolve()
    # Validate the metadata before starting either peer.
    native_command(args)
    scenarios = args.scenario
    if args.baseline:
        lines = [line for line in args.baseline.read_text().splitlines() if not line.startswith("#")]
        scenarios += [row["scenario"] for row in csv.DictReader(lines, delimiter="\t")]
    if not scenarios or len(set(scenarios)) != len(scenarios):
        parser.error("Provide distinct scenario keys")
    if args.hold_loading and scenarios != ["slow-navigation"]:
        parser.error("--hold-loading requires only --scenario slow-navigation")
    errors = []
    for scenario in scenarios:
        try:
            report = await asyncio.wait_for(scenario_run(scenario, args), 90)
            print(json.dumps({"scenario": scenario, "goal_verified": report["native"]["goal_verified"],
                              **report["counts"]}, ensure_ascii=False), flush=True)
        except Exception as error:
            errors.append(scenario)
            print(json.dumps({"scenario": scenario, "fixture_error": f"{type(error).__name__}: {error}"},
                             ensure_ascii=False), flush=True)
    if errors:
        raise SystemExit("Benchmark fixture errors: " + ", ".join(errors))


if __name__ == "__main__":
    asyncio.run(main())
