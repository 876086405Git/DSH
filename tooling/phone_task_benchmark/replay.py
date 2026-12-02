#!/usr/bin/env python3
"""Measure learned skill replay against its fresh read-plan training, at B only."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import subprocess

from delay_sensitivity import CASES, COUNTS, PHASES, indexed, nullable_sum, write_json
from run import native_command


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
NATIVE_MAIN = "io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneReplayBenchmark"
SOURCE_PATHS = ("app/android", "tooling/phone_task_benchmark", "app/pubspec.yaml", "app/pubspec.lock")


def checked_source(runtime, repo):
    """Require the exporter's pre-compilation and export checks, then check this checkout."""
    guard = runtime.get("source_guard")
    expected = {"source_head": runtime["source_head"], "source_tree": runtime["source_tree"], "git_status": ""}
    if (not isinstance(guard, dict) or guard.get("schema_version") != 1 or
            guard.get("paths") != list(SOURCE_PATHS) or
            any(guard.get(stage) != expected for stage in ("build_start", "export"))):
        raise ValueError("Runtime lacks matching clean source checks before compilation and export; "
                         "rebuild with the current ci-runtime.init.gradle")
    head, tree = subprocess.check_output(
        ["git", "rev-parse", "HEAD", "HEAD^{tree}"], cwd=repo, text=True).splitlines()
    if (runtime["source_head"], runtime["source_tree"]) != (head, tree):
        raise ValueError("Gradle runtime and replay checkout differ")
    status = subprocess.check_output(
        ["git", "status", "--porcelain=v1", "--untracked-files=all", "--", *SOURCE_PATHS], cwd=repo)
    if status:
        raise ValueError("Benchmark-relevant checkout is dirty; commit or restore sources and rebuild the runtime")
    return head, tree


def check_metrics(metrics):
    if type(metrics["goal_verified"]) is not bool:
        raise ValueError("Missing goal status")
    for field in COUNTS:
        nullable_sum([metrics[field]])
    if metrics["goal_verified"] and metrics["assertion_failures"]:
        raise ValueError("A verified goal retains failed assertions")
    phases = metrics["time_accounting_ms"]
    if phases is not None:
        if set(phases) != set(PHASES):
            raise ValueError("Incomplete phase ledger")
        total = nullable_sum(phases.values())
        elapsed = metrics["elapsed_ms"]
        if total is not None and elapsed is not None and total != elapsed:
            raise ValueError("Phase ledger does not reconcile")


def totals(rows):
    rows = list(rows)
    return {
        "scenario_count": len(rows),
        "all_goals_passed": all(row["goal_verified"] for row in rows) if rows else None,
        "timing_complete": bool(rows) and all(
            row.get("timing_complete") is True and row["elapsed_ms"] is not None and
            row["time_accounting_ms"] is not None and
            nullable_sum(row["time_accounting_ms"].values()) == row["elapsed_ms"] for row in rows),
        **{field: nullable_sum(row[field] for row in rows) if rows else None for field in COUNTS},
        "time_accounting_ms": {
            phase: nullable_sum((row["time_accounting_ms"] or {}).get(phase) for row in rows)
            if rows else None for phase in PHASES
        },
    }


def summarize(data):
    if (data["schema_version"], data["route"], data["main_delay_ms"], data["fast_delay_ms"]) != (1, "replay", 2000, 500):
        raise ValueError("Expected the fixed B replay experiment")
    rows = indexed(data["rows"], CASES)
    for row in rows.values():
        check_metrics(row["read_plan"])
        status = row["compilation"]["status"]
        if status not in ("compiled", "not_compiled", "training_failed"):
            raise ValueError("Unknown compilation status")
        replay = row["replay"]
        if status == "compiled":
            if not row["read_plan"]["goal_verified"] or replay is None:
                raise ValueError("Compiled rows need successful training and a recorded replay attempt")
            check_metrics(replay)
            if type(replay["replay_succeeded"]) is not bool:
                raise ValueError("Missing initial replay status")
            nullable_sum([replay["recovery_main_model_calls"]])
            if replay["stopped_at"] is not None and (
                type(replay["stopped_at"]) is not int or replay["stopped_at"] < 0
            ):
                raise ValueError("Invalid native stopped_at")
            if replay["replay_succeeded"] and (
                replay["stopped_at"] is not None or replay["recovery_main_model_calls"] != 0
            ):
                raise ValueError("A successful uninterrupted replay cannot contain recovery")
        elif replay is not None or not row["compilation"]["reason"]:
            raise ValueError("Uncompiled rows need a reason and no replay metrics")
        if status == "training_failed" and row["read_plan"]["goal_verified"]:
            raise ValueError("Training failure contradicts the goal status")
    compiled = [key for key in CASES if rows[key]["compilation"]["status"] == "compiled"]
    before = totals(rows[key]["read_plan"] for key in compiled)
    after = totals(rows[key]["replay"] for key in compiled)
    eligible = bool(compiled) and all(value["all_goals_passed"] and value["timing_complete"]
                                      for value in (before, after))
    return {
        "cohort": list(CASES), "scenario_count": len(CASES),
        "compiled_scenarios": compiled,
        "not_compiled": {key: rows[key]["compilation"] for key in CASES if key not in compiled},
        "read_plan_all24": totals(rows[key]["read_plan"] for key in CASES),
        "compiled_subset": {
            "scenario_count": len(compiled), "read_plan": before, "replay": after,
            "eligible_for_elapsed_comparison": eligible,
            "delta_elapsed_ms": after["elapsed_ms"] - before["elapsed_ms"] if eligible else None,
            "uninterrupted_successes": sum(rows[key]["replay"]["replay_succeeded"] for key in compiled),
            "recovered_goals": [key for key in compiled if rows[key]["replay"]["goal_verified"] and
                                not rows[key]["replay"]["replay_succeeded"]],
            "failed_goals": [key for key in compiled if not rows[key]["replay"]["goal_verified"]],
        },
    }


def show(value):
    if value is None:
        return "—"
    if type(value) is bool:
        return "是" if value else "否"
    return str(value).replace("|", "\\|").replace("\n", " ")


def write_tables(data, summary, out):
    rows = indexed(data["rows"], CASES)
    metric_fields = ("goal_verified", *COUNTS, *PHASES)
    replay_fields = ("replay_succeeded", "initial_replay_outcome", "stopped_at", "recovery_attempted",
                     "recovery_main_model_calls")
    fields = ("scenario", "compilation_status", "compilation_reason",
              *[route + "_" + field for route in ("read_plan", "replay") for field in metric_fields],
              *replay_fields)
    with (out / "cases.tsv").open("w", encoding="utf-8", newline="") as output:
        writer = csv.DictWriter(output, fields, delimiter="\t", lineterminator="\n")
        writer.writeheader()
        for key in CASES:
            row = rows[key]
            values = {"scenario": key, "compilation_status": row["compilation"]["status"],
                      "compilation_reason": row["compilation"]["reason"]}
            for route in ("read_plan", "replay"):
                metrics = row[route] or {}
                flat = {**metrics, **(metrics.get("time_accounting_ms") or {})}
                values.update({route + "_" + field: flat.get(field) for field in metric_fields})
            values.update({field: (row["replay"] or {}).get(field) for field in replay_fields})
            writer.writerow(values)
    subset = summary["compiled_subset"]
    lines = ["# read-plan 与技能回放：B 组实际结果", "",
             "主模型每次2000 ms，快模型设置500 ms；时间来自设备夹具逻辑钟。固定24题全部保留。",
             "第一遍为实际read-plan训练；第二遍重建设备、任务与时钟，只继承编译所得技能和实参。",
             "字符为实际模型可见工具正文的UTF-16长度；主请求为脚本模型请求，非真实provider计数。",
             "编译/保存脚本的宿主耗时未测且不在六段逻辑账中。没有把训练成本加到第二遍，也未测摊销次数。",
             "宿主CPU/文件IO（含回放脚本查询）不推进逻辑钟；恢复策略至多一次公开读屏，不重试写操作。",
             "‘回放成功’仅指首次脚本全程通过；‘最终目标’另外包含实际执行的恢复。未执行/未知为—，不是零。", "",
             "失败行的已知时长是已执行尝试及恢复成本，不表示完成整题；提前停止训练的完整指标为空。", "",
             "| 场景 | 编译状态/原因 | 主请求 read→replay | 字符 read→replay | ms read→replay | 回放成功 | 最终目标 | 偏离步（1起） | 恢复请求 |",
             "|---|---|---:|---:|---:|---|---|---:|---:|"]
    for key in CASES:
        row = rows[key]
        replay = row["replay"] or {}
        status = row["compilation"]["status"]
        reason = row["compilation"]["reason"]
        values = [key, status + (": " + reason if reason else "")]
        values += [show(row["read_plan"][field]) + " → " + show(replay.get(field))
                   for field in ("main_model_calls", "main_tool_output_chars", "elapsed_ms")]
        values += [replay.get(field) for field in
                   ("replay_succeeded", "goal_verified", "stopped_at", "recovery_main_model_calls")]
        lines.append("| " + " | ".join(show(value) for value in values) + " |")
    lines += ["", "## 固定覆盖与可编译子集", "",
              f"实际编出脚本 {len(summary['compiled_scenarios'])}/24；首次回放全程成功 {subset['uninterrupted_successes']}。",
              "子集按本次真实编译结果列明，失败回放不从子集删除；其余题仍在上表。",
              "子集场景：" + (", ".join(summary["compiled_scenarios"]) or "无") + "。", "",
              "| 同一可编译子集 | 主请求 | 字符 | 逻辑ms | 全部目标通过 | 时间完整 |",
              "|---|---:|---:|---:|---|---|"]
    for route in ("read_plan", "replay"):
        value = subset[route]
        lines.append("| " + " | ".join(show(item) for item in [route, value["main_model_calls"],
                     value["main_tool_output_chars"], value["elapsed_ms"], value["all_goals_passed"],
                     value["timing_complete"]]) + " |")
    lines += ["", "子集总时长差（replay−read-plan）：" + show(subset["delta_elapsed_ms"]) +
              " ms。只有两边全部原目标通过且账本完整才报告差值；不将子集收益外推到全部24题。", "",
              "## 每题六段账", "",
              "最后一列为未分配；已知各段之和核对实际elapsed_ms。—保留未执行或未知。", "",
              "| 场景/路线 | 主模型 | 快模型 | 读屏 | 派发 | 设备等待 | 人工等待 | 未分配 |",
              "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for key in CASES:
        for route in ("read_plan", "replay"):
            metrics = rows[key][route] or {}
            phases = metrics.get("time_accounting_ms") or {}
            lines.append("| " + " | ".join([key + "/" + route, *[show(phases.get(p)) for p in PHASES]]) + " |")
    lines += ["", "原始训练请求、编译结果、首次回放及恢复结果见native-result.json；命令、来源与运行时另存。",
              "设备、真实provider、Flutter codec均未在本实验执行；这不是端到端真机延迟。", ""]
    (out / "summary.md").write_text("\n".join(lines), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-classpath", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--java")
    args = parser.parse_args()
    args.build = None  # Replay requires the real skill classes in Gradle's Test runtime.
    args.native_classpath = args.native_classpath.resolve()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    runtime_bytes = args.native_classpath.read_bytes()
    runtime = json.loads(runtime_bytes)
    head, tree = checked_source(runtime, REPO)
    source = {"source_head": head, "source_tree": tree, "native": "gradle_test_runtime",
              "source_guard": runtime["source_guard"],
              "runtime_metadata_sha256": hashlib.sha256(runtime_bytes).hexdigest(),
              "device": "NOT_RUN", "real_provider": "NOT_RUN", "flutter_codec": "NOT_RUN",
              "compilation_elapsed_ms": None, "compilation_time_scope": "not_measured_outside_logical_clock"}
    (out / "gradle-runtime.json").write_bytes(runtime_bytes)
    write_json(out / "source.json", source)
    command = [*native_command(args), NATIVE_MAIN]
    stdout, stderr = out / "stdout.log", out / "stderr.log"
    with stdout.open("wb") as log, stderr.open("wb") as err:
        result = subprocess.run(command, cwd=REPO, stdout=log, stderr=err)
    receipt = {"argv": command, "cwd": str(REPO), "exit_code": result.returncode,
               "stdout_sha256": hashlib.sha256(stdout.read_bytes()).hexdigest(),
               "stderr_sha256": hashlib.sha256(stderr.read_bytes()).hexdigest()}
    write_json(out / "command.json", receipt)
    if result.returncode:
        raise SystemExit("Replay process failed; raw logs and command are preserved")
    data = json.loads(stdout.read_text(encoding="utf-8"))
    write_json(out / "native-result.json", data)
    summary = summarize(data)
    write_json(out / "results.json", {"source": source, "summary": summary, "measurement": data})
    write_tables(data, summary, out)
    print("PHONE_REPLAY_SUMMARY " + json.dumps(summary, ensure_ascii=False), flush=True)
    print((out / "summary.md").read_text(encoding="utf-8"), end="", flush=True)
    print("PHONE_REPLAY_ARTIFACTS " + json.dumps({name: hashlib.sha256((out / name).read_bytes()).hexdigest()
          for name in ("source.json", "native-result.json", "results.json", "cases.tsv", "summary.md")}), flush=True)


if __name__ == "__main__":
    main()
