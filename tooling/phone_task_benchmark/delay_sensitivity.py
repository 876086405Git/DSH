#!/usr/bin/env python3
"""Execute fixed-cohort model-delay comparisons; never extrapolate task timings."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

from run import native_command

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
PHASES = ("main_model", "fast_model", "capture", "dispatch", "device_wait", "user_wait", "unallocated")
COUNTS = ("main_model_calls", "fast_model_calls", "main_tool_output_chars", "fast_observation_chars", "elapsed_ms")
# Fixed before changing any delays. The existing non-equivalent captcha case is
# excluded once; a new failure at a parameter point never changes this cohort.
CASES = tuple(sorted((
    "search-results", "form-submit", "toggle-setting", "paged-list",
    "cold-start-popup", "slow-navigation", "continuous-feed", "duplicate-buttons",
    "keyboard-obscures", "mid-task-confirmation", "read-shelf", "read-order",
    "draft-save", "login-wall-handoff", "gate-send-denied", "gate-delete-denied",
    "web-page-two", "web-filter", "collect-until", "collect-repeat-stop",
    "background-read", "background-collect-one", "visual-empty-handoff", "visual-text-fallback",
)))
EXCLUDED = "login-code-refused-handoff"
MANDATORY = (("A", 200, 200), ("B", 2000, 500), ("C", 5000, 800), ("D", 8000, 1200))
NATIVE_MAIN = "io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDelayBenchmark"


def points_for(suite, requested=()):
    if suite == "mandatory":
        return list(MANDATORY)
    if suite == "coarse":
        pairs = {(main, main * numerator // denominator)
                 for main in (200, 2000, 5000, 8000)
                 for numerator, denominator in ((0, 1), (1, 10), (1, 4), (1, 2), (3, 4), (1, 1), (3, 2), (2, 1))}
        pairs.update((main, fast) for _, main, fast in MANDATORY)
        names = {(main, fast): name for name, main, fast in MANDATORY}
        return [(names.get((main, fast), f"M{main}-F{fast}"), main, fast) for main, fast in sorted(pairs)]
    pairs = set()
    for text in requested:
        main, fast = (int(value) for value in text.split(":"))
        if min(main, fast) < 0:
            raise ValueError("Delay overrides must be nonnegative")
        pairs.add((main, fast))
    if not pairs:
        raise ValueError("--suite points requires at least one --point MAIN_MS:FAST_MS")
    return [(f"M{main}-F{fast}", main, fast) for main, fast in sorted(pairs)]


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def nullable_sum(values):
    values = list(values)
    if any(value is not None and (type(value) is not int or value < 0) for value in values):
        raise ValueError("Counters and durations must be nonnegative integers or null")
    return None if any(value is None for value in values) else sum(values)


def incomplete(key, message):
    return {"scenario": key, "goal_verified": False, "execution_error": message,
            **{field: None for field in COUNTS}, "time_accounting_ms": None,
            "assertion_failures": [message]}


def indexed(rows, expected):
    result = {}
    for row in rows:
        key = row["scenario"]
        if key in result or key not in expected:
            raise ValueError(f"Duplicate or unexpected scenario: {key}")
        result[key] = row
    if set(result) != set(expected):
        raise ValueError("Missing scenario rows; the cohort cannot shrink")
    return result


def aggregate(rows):
    if set(rows) != set(CASES):
        raise ValueError("An aggregate requires the original fixed 24 keys")
    complete = True
    for key in CASES:
        row = rows[key]
        phases = row.get("time_accounting_ms")
        elapsed = row.get("elapsed_ms")
        if type(row.get("goal_verified")) is not bool:
            raise ValueError(f"Missing goal status: {key}")
        if row["goal_verified"] and row.get("assertion_failures"):
            raise ValueError(f"A verified row retains a failed assertion: {key}")
        if phases is None:
            complete = False
        else:
            if set(phases) != set(PHASES):
                raise ValueError(f"Incomplete phase keys: {key}")
            actual = nullable_sum(phases.values())
            if elapsed is not None and actual != elapsed:
                raise ValueError(f"Phase ledger does not reconcile: {key}")
        if elapsed is None or row.get("execution_error") or row.get("timing_complete") is False:
            complete = False
    return {
        "scenario_count": len(CASES),
        "all_goals_passed": all(rows[key]["goal_verified"] for key in CASES),
        "timing_complete": complete,
        **{field: nullable_sum(rows[key].get(field) for key in CASES) for field in COUNTS},
        "time_accounting_ms": {
            phase: nullable_sum((rows[key].get("time_accounting_ms") or {}).get(phase) for key in CASES)
            for phase in PHASES
        },
        "failed_scenarios": [key for key in CASES if not rows[key]["goal_verified"]],
        "unknown_elapsed_scenarios": [key for key in CASES if rows[key].get("elapsed_ms") is None],
    }


def compare(routes):
    totals = {route: aggregate(rows) for route, rows in routes.items()}
    complete = {route: value["all_goals_passed"] and value["timing_complete"] for route, value in totals.items()}
    # Preserve the original three-route rule when the optional baseline fails.
    eligible = all(complete[route] for route in ("single", "run", "task"))
    result = {
        "eligible_for_comparison": eligible,
        "routes": totals,
        "delta_single_ms": totals["task"]["elapsed_ms"] - totals["single"]["elapsed_ms"] if eligible else None,
        "delta_run_ms": totals["task"]["elapsed_ms"] - totals["run"]["elapsed_ms"] if eligible else None,
    }
    if "read_plan" in totals:
        read_eligible = complete["task"] and complete["read_plan"]
        result.update({
            "eligible_for_read_plan_comparison": read_eligible,
            "all_four_routes_complete": eligible and complete["read_plan"],
            "delta_read_plan_ms": totals["task"]["elapsed_ms"] - totals["read_plan"]["elapsed_ms"]
                if read_eligible else None,
        })
    return result


def observed_boundaries(points):
    """Only adjacent actual measurements bracket a sign change; no interpolation."""
    result = []
    for main in sorted({point["main_delay_ms"] for point in points}):
        ordered = sorted((point for point in points if point["main_delay_ms"] == main),
                         key=lambda point: point["fast_delay_ms"])
        for field, eligibility in (("delta_single_ms", "eligible_for_comparison"),
                                   ("delta_run_ms", "eligible_for_comparison"),
                                   ("delta_read_plan_ms", "eligible_for_read_plan_comparison")):
            for point in ordered:
                if point.get(eligibility, False) and point[field] == 0:
                    result.append({"main_delay_ms": main, "comparison": field, "kind": "observed_tie",
                                   "fast_ms": point["fast_delay_ms"]})
            for left, right in zip(ordered, ordered[1:]):
                if not (left.get(eligibility, False) and right.get(eligibility, False)):
                    continue
                a, b = left[field], right[field]
                if (a < 0 < b) or (b < 0 < a):
                    result.append({"main_delay_ms": main, "comparison": field, "kind": "observed_bracket",
                                   "fast_ms": [left["fast_delay_ms"], right["fast_delay_ms"]],
                                   "actual_delta_ms": [a, b]})
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path)
    parser.add_argument("--native-classpath", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--java")
    parser.add_argument("--dart", default="dart")
    parser.add_argument("--suite", choices=("mandatory", "coarse", "points"), default="mandatory")
    parser.add_argument("--point", action="append", default=[], metavar="MAIN_MS:FAST_MS")
    parser.add_argument("--plan-only", action="store_true")
    parser.add_argument("--include-read-plans", action="store_true",
                        help="Also execute the existing READS_AND_ACTIONS baseline")
    args = parser.parse_args()
    try:
        if args.point and args.suite != "points":
            parser.error("--point requires --suite points")
        points = points_for(args.suite, args.point)
    except (ValueError, TypeError) as error:
        parser.error(str(error))
    plan = {"schema_version": 1, "cohort": list(CASES), "excluded_before_measurement": [EXCLUDED],
            "points": [{"name": name, "main_delay_ms": main, "fast_delay_ms": fast} for name, main, fast in points],
            "legacy_control": True, "uniform_override_includes_slow_special_delays": True}
    if args.include_read_plans:
        plan["include_read_plans"] = True
    if args.plan_only:
        print(json.dumps(plan, ensure_ascii=False, indent=2))
        return
    if args.build is None or args.out is None:
        parser.error("--build and --out are required for execution")
    args.build = args.build.resolve()
    args.out = args.out.resolve()
    if args.native_classpath:
        args.native_classpath = args.native_classpath.resolve()
    args.out.mkdir(parents=True, exist_ok=False)
    write_json(args.out / "plan.json", plan)
    commands = []
    errors = []
    baseline_cache = {}
    source_head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=REPO, text=True).strip()
    source_tree = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], cwd=REPO, text=True).strip()
    provenance = {"source_head": source_head, "source_tree": source_tree,
                  "native": "gradle_test_runtime" if args.native_classpath else "standalone",
                  "real_provider": "NOT_RUN", "device": "NOT_RUN", "flutter_codec": "NOT_RUN"}
    for name in ("dart-inputs.json", "native-inputs.json"):
        path = args.build / name
        if path.exists():
            manifest = json.loads(path.read_text())
            if manifest["head"] != source_head:
                raise ValueError(f"{name} belongs to a different source head")
            shutil.copyfile(path, args.out / name)
    if args.native_classpath:
        runtime = json.loads(args.native_classpath.read_text())
        if runtime["source_head"] != source_head or runtime["source_tree"] != source_tree:
            raise ValueError("Gradle runtime and measurement checkout differ")
        shutil.copyfile(args.native_classpath, args.out / "gradle-runtime.json")
    write_json(args.out / "source.json", provenance)
    java = native_command(args)

    def execute(name, command, folder):
        folder.mkdir(parents=True, exist_ok=True)
        stdout, stderr = folder / "stdout.log", folder / "stderr.log"
        record = {"name": name, "argv": command, "cwd": str(REPO)}
        commands.append(record)
        try:
            with stdout.open("w") as out, stderr.open("w") as err:
                result = subprocess.run(command, cwd=REPO, stdout=out, stderr=err)
            record["exit_code"] = result.returncode
        except OSError as error:
            record["exit_code"] = None
            record["execution_error"] = f"{type(error).__name__}: {error}"
        record["stdout"] = str(stdout.relative_to(args.out))
        record["stderr"] = str(stderr.relative_to(args.out))
        write_json(args.out / "commands.json", commands)
        if record["exit_code"] != 0:
            errors.append(name)
        return record, stdout

    def baseline(route, delay):
        cache_key = (route, delay)
        if cache_key in baseline_cache:
            return baseline_cache[cache_key]
        mode = "legacy" if delay is None else str(delay)
        folder = args.out / "baseline" / mode / route
        expected = (*CASES, EXCLUDED) if delay is None else CASES
        record, output = execute(f"{route}/{mode}", [*java, NATIVE_MAIN, route, mode,
                                *(["--all"] if delay is None else [])], folder)
        if record["exit_code"] == 0:
            data = json.loads(output.read_text())
            if data["schema_version"] != 1 or data["route"] != route or data["main_delay_ms"] != delay:
                raise ValueError("Baseline identity does not match its invocation")
            rows = indexed(data["rows"], expected)
            write_json(folder / "result.json", data)
        else:
            rows = {key: incomplete(key, "Baseline process failed; see command log") for key in expected}
        baseline_cache[cache_key] = rows
        return rows

    def task(name, main_delay, fast_delay):
        expected = (*CASES, EXCLUDED) if main_delay is None else CASES
        folder = args.out / "task" / name
        command = [sys.executable, str(HERE / "run.py"), "--build", str(args.build),
                   "--out", str(folder), "--dart", args.dart]
        if args.java:
            command += ["--java", args.java]
        if args.native_classpath:
            command += ["--native-classpath", str(args.native_classpath)]
        if main_delay is not None:
            command += ["--main-delay-ms", str(main_delay), "--fast-delay-ms", str(fast_delay)]
        for key in expected:
            command += ["--scenario", key]
        execute(f"task/{name}", command, args.out / "logs" / name)
        rows = {}
        for key in expected:
            path = folder / key / "result.json"
            if not path.exists():
                errors.append(f"task/{name}/{key}: missing result")
                rows[key] = incomplete(key, "No task result; see command log")
                continue
            raw = json.loads(path.read_text(encoding="utf-8"))
            if raw["scenario"] != key or raw["control"] != "original_scenario":
                raise ValueError("Task identity/control mismatch")
            delay = raw["model_delay"]
            if (delay["main_ms"], delay["fast_ms"]) != (main_delay, fast_delay):
                raise ValueError("Task delay override differs from the parameter point")
            if main_delay is not None:
                if any(call["think_ms"] != main_delay for call in raw.get("main_mcp", [])):
                    raise ValueError("A main request escaped the uniform delay override")
                if any(call["think_ms"] != fast_delay for call in raw.get("dart", {}).get("requests", [])):
                    raise ValueError("A fast request escaped the uniform delay override")
            native, counts = raw.get("native", {}), raw.get("counts", {})
            rows[key] = {"scenario": key, "goal_verified": native.get("goal_verified", False),
                         **{field: counts.get(field) for field in COUNTS},
                         "time_accounting_ms": native.get("time_accounting_ms"),
                         "timing_complete": native.get("timing_complete", False),
                         "assertion_failures": native.get("assertion_failures", []),
                         "execution_error": raw.get("fixture_error")}
        return rows

    summaries, case_rows, rankings = [], [], []
    raw_legacy = None
    baseline_routes = ("single", "run", "read_plan") if args.include_read_plans else ("single", "run")
    for name, main_delay, fast_delay in [("legacy", None, None), *points]:
        all_routes = {route: baseline(route, main_delay) for route in baseline_routes}
        all_routes["task"] = task(name, main_delay, fast_delay)
        routes = {route: {key: rows[key] for key in CASES} for route, rows in all_routes.items()}
        summary = {"name": name, "main_delay_ms": main_delay, "fast_delay_ms": fast_delay, **compare(routes)}
        summaries.append(summary)
        write_json(args.out / "points" / (name + ".json"), {"summary": summary, "rows": all_routes})
        if name == "legacy":
            raw_legacy = all_routes
        for route, rows in all_routes.items():
            for key, row in sorted(rows.items()):
                case_rows.append({"profile": name, "main_delay_ms": main_delay, "fast_delay_ms": fast_delay,
                                  "route": route, **row})
        ordered = sorted(routes["task"].values(), key=lambda row: (
            row.get("fast_model_calls") is None, -(row.get("fast_model_calls") or 0), row["scenario"]))
        for rank, row in enumerate(ordered, 1):
            rankings.append({"profile": name, "rank": rank, "scenario": row["scenario"],
                             "fast_model_calls": row.get("fast_model_calls"),
                             "goal_verified": row["goal_verified"], "elapsed_ms": row.get("elapsed_ms")})

    negative_command = [sys.executable, str(HERE / "run.py"), "--build", str(args.build),
                        "--out", str(args.out / "negative-loading"), "--scenario", "slow-navigation",
                        "--hold-loading", "--dart", args.dart]
    if args.java:
        negative_command += ["--java", args.java]
    if args.native_classpath:
        negative_command += ["--native-classpath", str(args.native_classpath)]
    execute("persistent-loading", negative_command, args.out / "logs" / "negative-loading")
    negative_path = args.out / "negative-loading" / "slow-navigation" / "result.json"
    negative = json.loads(negative_path.read_text(encoding="utf-8")) if negative_path.exists() else {}
    if (negative.get("native", {}).get("goal_verified") is not False or
            not any(call["request"]["params"]["name"] == "task" for call in negative.get("main_mcp", []))):
        errors.append("persistent-loading did not demonstrate a failed goal after an actual task")

    if not summaries[0]["eligible_for_comparison"]:
        errors.append("The fresh legacy control did not complete the original fixed 24 goals and timings")

    # Legacy is a fresh control, not a cached 200/200 point. Its slow requests
    # retain the original 500 ms exceptions; both exceptions are overridden in A.
    legacy_all_totals = {
        route: {"executed_count": len(rows), "verified_count": sum(row["goal_verified"] for row in rows.values()),
                **{field: nullable_sum(row.get(field) for row in rows.values()) for field in COUNTS}}
        for route, rows in raw_legacy.items()
    }
    uniform_a = next((point for point in summaries if (point["main_delay_ms"], point["fast_delay_ms"]) == (200, 200)), None)
    a_vs_legacy = None
    if uniform_a is not None:
        valid = uniform_a["eligible_for_comparison"] and summaries[0]["eligible_for_comparison"]
        a_vs_legacy = {"eligible_for_comparison": valid,
                       "actual_route_delta_ms": {route: uniform_a["routes"][route]["elapsed_ms"] -
                           summaries[0]["routes"][route]["elapsed_ms"] for route in ("single", "run", "task")} if valid else None}
        if args.include_read_plans:
            current, previous = uniform_a["routes"]["read_plan"], summaries[0]["routes"]["read_plan"]
            read_valid = all(row["all_goals_passed"] and row["timing_complete"] for row in (current, previous))
            a_vs_legacy.update({
                "read_plan_eligible_for_comparison": read_valid,
                "read_plan_actual_delta_ms": current["elapsed_ms"] - previous["elapsed_ms"] if read_valid else None,
            })
    result = {"schema_version": 1, **plan, "source": provenance, "summaries": summaries,
              "legacy_all_25_descriptive_totals": legacy_all_totals, "uniform_a_vs_legacy": a_vs_legacy,
              "observed_boundaries": observed_boundaries(summaries[1:]),
              "execution_errors": errors, "negative_goal_verified": negative.get("native", {}).get("goal_verified"),
              "legacy_all_25": raw_legacy}
    write_json(args.out / "results.json", result)
    fields = ("profile", "main_delay_ms", "fast_delay_ms", "route", "scenario", "goal_verified",
              *COUNTS, *PHASES)
    with (args.out / "cases.tsv").open("w") as output:
        writer = csv.DictWriter(output, fields, delimiter="\t", lineterminator="\n", extrasaction="ignore")
        writer.writeheader()
        for row in case_rows:
            writer.writerow({**row, **(row.get("time_accounting_ms") or {})})
    with (args.out / "fast-requests.tsv").open("w") as output:
        writer = csv.DictWriter(output, ("profile", "rank", "scenario", "fast_model_calls", "goal_verified", "elapsed_ms"),
                                delimiter="\t", lineterminator="\n")
        writer.writeheader()
        writer.writerows(rankings)
    lines = ["# 模型延时的实际参数实验", "",
             "固定同一批 24 个场景；失败、未知和未完成都保留，不因参数变化缩小集合。",
             "legacy 保留旧慢导航 500 ms；A/B/C/D 统一覆盖每次主、快请求，包括这两个特例。",
             "主侧按原脚本请求计，task 路线经过 MCP；快侧是实际 localhost HTTP send。时间是事件夹具逻辑时间。",
             "原三路线按原条件比较；可选 read-plan 另按 task/read-plan 两路线的完整目标和计时判断。",
             "目标失败或耗时未知的对应比较只展示已知计数，不报告该项胜负或区间。", "",
             "| 参数 | 主/快 ms | 可比较 | 逐步 ms | run ms | task ms | task−逐步 | task−run |",
             "|---|---|---|---:|---:|---:|---:|---:|"]
    def show(value):
        return "未知" if value is None else str(value)
    for point in summaries:
        mode = "legacy" if point["main_delay_ms"] is None else f'{point["main_delay_ms"]}/{point["fast_delay_ms"]}'
        routes = point["routes"]
        values = [point["name"], mode, str(point["eligible_for_comparison"]).lower(),
                  *[show(routes[route]["elapsed_ms"]) for route in ("single", "run", "task")],
                  show(point["delta_single_ms"]), show(point["delta_run_ms"])]
        lines.append("| " + " | ".join(values) + " |")
    if args.include_read_plans:
        lines += ["", "## 可选 read-plan 比较", "",
                  "原表的可比较列只检查原三路线；下面分别列新比较资格和四路线整体完整性。",
                  "", "| 参数 | read-plan 主请求 | read-plan ms | task−read-plan | 新比较可用 | 四路线完整 |",
                  "|---|---:|---:|---:|---|---|"]
        for point in summaries:
            data = point["routes"]["read_plan"]
            lines.append("| " + " | ".join([
                point["name"], show(data["main_model_calls"]), show(data["elapsed_ms"]),
                show(point["delta_read_plan_ms"]), str(point["eligible_for_read_plan_comparison"]).lower(),
                str(point["all_four_routes_complete"]).lower(),
            ]) + " |")
    lines += ["", "## 六段实际累计时间", "",
              "七列中的最后一列为未分配；各项直接取钟上互斥累计，不用调用次数乘延时反推。",
              "", "| 参数/路线 | 主侧 | 快侧 | 捕获 | 派发 | 设备等待 | 人工等待 | 未分配 |",
              "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for point in summaries:
        for route, data in point["routes"].items():
            lines.append("| " + " | ".join([point["name"] + "/" + route,
                         *[show(data["time_accounting_ms"][phase]) for phase in PHASES]]) + " |")
    lines += ["", "逐题快请求数按降序保存在 fast-requests.tsv；相同次数按场景键排序，未知排最后。",
              "observed_boundaries 只列相邻实际有效测量的变号区间和实际平局点，不插值、不假定全域单调。",
              "未测区间仍未知；新的平衡点必须用 --suite points --point 主毫秒:快毫秒再次执行。",
              "全部已选路线的原始结果、失败信息和命令保留在同一输出目录。", ""]
    (args.out / "summary.md").write_text("\n".join(lines), encoding="utf-8")
    inputs = [HERE / name for name in ("delay_sensitivity.py", "run.py", "dart/worker.dart")]
    write_json(args.out / "source-sha256.json",
               {str(path.relative_to(REPO)): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs})
    for point in summaries:
        print("PHONE_DELAY_POINT " + json.dumps(point, ensure_ascii=False), flush=True)
    print("PHONE_DELAY_LEGACY_ALL25 " + json.dumps(legacy_all_totals, ensure_ascii=False), flush=True)
    print("PHONE_DELAY_A_VS_LEGACY " + json.dumps(a_vs_legacy, ensure_ascii=False), flush=True)
    print("PHONE_DELAY_BOUNDARIES " + json.dumps(result["observed_boundaries"], ensure_ascii=False), flush=True)
    print("PHONE_DELAY_NEGATIVE " + json.dumps({
        "scenario": "slow-navigation", "goal_verified": negative.get("native", {}).get("goal_verified"),
        "original_checks": negative.get("native", {}).get("original_checks"),
        "counts": negative.get("counts"),
    }, ensure_ascii=False), flush=True)
    print("PHONE_DELAY_CASES_TSV_BEGIN", flush=True)
    print((args.out / "cases.tsv").read_text(), end="", flush=True)
    print("PHONE_DELAY_CASES_TSV_END", flush=True)
    print("PHONE_DELAY_FAST_REQUESTS_TSV_BEGIN", flush=True)
    print((args.out / "fast-requests.tsv").read_text(), end="", flush=True)
    print("PHONE_DELAY_FAST_REQUESTS_TSV_END", flush=True)
    print("PHONE_DELAY_ARTIFACTS " + json.dumps({name: hashlib.sha256((args.out / name).read_bytes()).hexdigest()
        for name in ("plan.json", "results.json", "cases.tsv", "fast-requests.tsv", "summary.md", "source.json")}), flush=True)
    print(json.dumps({"source_head": source_head, "parameter_points": len(points),
                      "cohort_size": len(CASES), "execution_errors": errors,
                      "results": str(args.out / "results.json")}, ensure_ascii=False))
    if errors:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
