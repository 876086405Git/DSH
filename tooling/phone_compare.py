#!/usr/bin/env python3
"""Compare phone benchmark counters or bounded native exports; standard library only."""
import argparse
from dataclasses import dataclass
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
import re
import sys

from phone_eval import Invalid, MAX_FILE, METRICS, identifier, integer, parse, require

BENCHMARK_METRICS = ("model_calls", "screen_reads", "wait_ms", "output_chars", "user_wait_ms", "elapsed_ms", "confirmations")
BENCHMARK_EXTRA = ("capture_nodes", "dispatches", "handoffs", "ocr_calls", "events", "wait_events", "noise_events")
EVENT_METRICS = ("events", "wait_events", "noise_events")
EVENT_TYPES = ("content_changed", "window_changed", "text_changed")
NATIVE_METRICS = ("model_calls", "tool_calls", "screen_reads", "wait_ms", "phone_ms", "user_wait_ms",
                  "model_engine_ms", "output_chars", "elapsed_ms", "input_tokens", "output_tokens", "cached_input_tokens")
NATIVE_FIELDS = {"schema_version", "source", "trace_id", "task_id", "completed", "calls_truncated", "waits_truncated",
                 "elapsed_scope", "model_scope", "metrics", "elapsed_ms", "phone_ms", "user_wait_ms",
                 "model_engine_ms", "model_ms", "engine_model_ms", "tool_calls", "calls", "model_requests"}
MISSING = "missing"
UNKNOWN = "unknown"


@dataclass(frozen=True)
class Report:
    kind: str
    metrics: tuple
    rows: dict


def benchmark(text):
    lines = text.splitlines()
    versions = {"# phone-device-benchmark-v1": BENCHMARK_METRICS,
                "# phone-device-benchmark-v2": BENCHMARK_METRICS + BENCHMARK_EXTRA,
                "# phone-device-benchmark-events-v1": EVENT_METRICS}
    require(bool(lines) and lines[0] in versions, "unsupported_benchmark_version")
    metrics = versions[lines[0]]
    events = metrics == EVENT_METRICS
    dimensions = ("scenario", "bucket_start_ms", "event_type") if events else ("scenario",)
    body = [line for line in lines[1:] if line and not line.startswith("#")]
    columns = dimensions + metrics
    require(bool(body) and body[0].split("\t") == list(columns), "invalid_benchmark_columns")
    rows = {}
    for line in body[1:]:
        cells = line.split("\t")
        require(len(cells) == len(columns), "invalid_benchmark_row")
        require(identifier(cells[0]), "invalid_scenario")
        key = tuple(cells[:len(dimensions)])
        if events:
            require(re.fullmatch(r"0|[1-9][0-9]{0,15}", cells[1]) and integer(int(cells[1]))
                    and int(cells[1]) % 1000 == 0 and cells[2] in EVENT_TYPES, "invalid_event_bucket")
            key = (cells[0], int(cells[1]), cells[2])
        require(key not in rows, "duplicate_benchmark_row")
        require(all(re.fullmatch(r"0|[1-9][0-9]{0,15}", cell) for cell in cells[len(dimensions):]), "invalid_benchmark_counter")
        values = [int(cell) for cell in cells[len(dimensions):]]
        require(all(integer(value) for value in values), "invalid_benchmark_counter")
        row = dict(zip(metrics, values))
        if "events" in row:
            require(row["wait_events"] <= row["events"] and row["noise_events"] <= row["events"], "invalid_event_counts")
            require(not events or row["events"] > 0, "empty_event_bucket")
        rows[key] = row
    require(events or bool(rows), "empty_benchmark")
    return Report("events" if events else "benchmark", metrics, rows)


def native(data, scenario):
    require(isinstance(data, dict) and set(data) == NATIVE_FIELDS, "invalid_native_fields")
    require(type(data["schema_version"]) is int and data["schema_version"] == 1, "unsupported_native_version")
    require(data["source"] == "runtime_counter" and data["completed"] is True, "native_not_completed")
    require(data["elapsed_scope"] == "native_task", "unsupported_elapsed_scope")
    require(data["model_scope"] in ("unknown", "engine_turn"), "unsupported_model_scope")
    require(type(data["calls_truncated"]) is bool and type(data["waits_truncated"]) is bool, "invalid_coverage_flags")
    require(data["task_id"] is None or integer(data["task_id"]), "invalid_task_id")
    require(isinstance(data["trace_id"], str) and re.fullmatch(
        r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}-[1-9][0-9]*", data["trace_id"]), "invalid_trace_id")
    metrics = data["metrics"]
    require(isinstance(metrics, dict) and set(metrics) == set(METRICS), "invalid_native_metrics")
    require(all(value is None or integer(value) for value in metrics.values()), "invalid_native_counter")
    require(metrics["misoperations"] is None and metrics["main_interruptions"] is None, "manual_metrics_in_runtime_export")
    if data["model_scope"] == "unknown":
        require(all(metrics[name] is None for name in METRICS[:4]), "unknown_model_scope_has_counters")
    if metrics["input_tokens"] is not None and metrics["cached_input_tokens"] is not None:
        require(metrics["cached_input_tokens"] <= metrics["input_tokens"], "cached_input_exceeds_input")
    for name in ("elapsed_ms", "phone_ms", "user_wait_ms", "model_engine_ms", "model_ms", "engine_model_ms"):
        require(data[name] is None or integer(data[name]), "invalid_native_time")
    require(integer(data["elapsed_ms"]) and integer(data["tool_calls"]), "invalid_native_total")
    require(all(data[name] is None or data[name] <= data["elapsed_ms"]
                for name in ("phone_ms", "user_wait_ms", "model_engine_ms")), "invalid_native_partition")
    calls = data["calls"]
    require(isinstance(calls, list) and isinstance(data["model_requests"], list), "invalid_native_details")
    require(len(calls) <= data["tool_calls"] and (data["calls_truncated"] or len(calls) == data["tool_calls"]),
            "incomplete_native_calls")
    require(all(isinstance(call, dict) and integer(call.get("response_chars")) for call in calls), "invalid_response_chars")
    chars = sum(call["response_chars"] for call in calls)
    require(integer(chars), "response_chars_overflow")
    row = {name: metrics[name] for name in METRICS[:4]}
    row.update({name: data[name] for name in ("tool_calls", "elapsed_ms", "phone_ms", "user_wait_ms", "model_engine_ms")})
    # A native export has neither capture counts nor complete device-wait totals.
    # Phone execution time includes other work; step prefixes cannot fill that gap.
    row.update(screen_reads=None, wait_ms=None, output_chars=None if data["calls_truncated"] else chars)
    if data["calls_truncated"]:
        row.update(phone_ms=None, model_engine_ms=None)
    if data["waits_truncated"]:
        row.update(phone_ms=None, user_wait_ms=None, model_engine_ms=None)
    parts = [row[name] for name in ("phone_ms", "user_wait_ms", "model_engine_ms")]
    if all(value is not None for value in parts):
        require(sum(parts) == row["elapsed_ms"], "invalid_native_partition")
    return Report("native", NATIVE_METRICS, {(scenario,): row})


def load(path, scenario=None):
    with path.open("rb") as stream:
        raw = stream.read(MAX_FILE + 1)
    require(len(raw) <= MAX_FILE, "report_too_large")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Invalid("invalid_utf8") from None
    if text.lstrip().startswith("{"):
        label = scenario or "task"
        require(identifier(label), "invalid_scenario_label")
        try:
            data = parse(text)
        except Invalid:
            raise
        except ValueError:
            # Python rejects an oversized integer before the numeric whitelist.
            raise Invalid("invalid_json_number") from None
        return native(data, label)
    require(scenario is None, "scenario_label_only_for_native")
    return benchmark(text)


def compare(before, after):
    require(before.kind == after.kind, "incompatible_report_kinds")
    rows = []
    metrics = tuple(dict.fromkeys(before.metrics + after.metrics))
    for key in sorted(before.rows.keys() | after.rows.keys()):
        for metric in metrics:
            left = before.rows[key].get(metric) if key in before.rows else MISSING
            right = after.rows[key].get(metric) if key in after.rows else MISSING
            known = type(left) is int and type(right) is int
            delta = right - left if known else None
            percent = None
            if known and left > 0:
                percent = (Decimal(delta) * 100 / Decimal(left)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            rows.append((*key, metric, left, right, delta, percent))
    return rows


def render(rows, kind, output_format="markdown"):
    def number(value, signed=False):
        if value is None:
            return UNKNOWN
        return f"{value:+d}" if signed else str(value)

    cells = []
    for row in rows:
        *key, metric, left, right, delta, percent = row
        cells.append((*map(str, key), metric, number(left), number(right), number(delta, signed=True),
                      UNKNOWN if percent is None else f"{percent:+.2f}%"))
    dimensions = ("scenario", "bucket_start_ms", "event_type") if kind == "events" else ("scenario",)
    columns = dimensions + ("metric", "before", "after", "delta", "change_pct")
    if output_format == "tsv":
        return "\n".join(["# phone-counter-comparison-v1", f"# source={kind}",
                          "\t".join(columns), *("\t".join(row) for row in cells)]) + "\n"
    scope = {"benchmark": "合成设备基准；model_calls 是脚本轮次，耗时来自假时钟。",
             "events": "合成设备事件；按场景起点的 1000ms 虚拟时间桶及类型对齐。缺桶不推零。",
             "native": "原生任务窗口（native_task）；不代表完整评测题耗时。"}[kind]
    return "\n".join(["# 手机操控计数对比", "", scope,
                      "差值为 after − before；减少显示负数。unknown 是证据不足，missing 是该侧没有场景；基数为零时百分比未知。",
                      "这些差值不证明任务成功、安全或真机提速。", "",
                      "| " + " | ".join(columns) + " |", "|" + "|".join(["---"] * (len(dimensions) + 1) + ["---:"] * 4) + "|",
                      *("| " + " | ".join(row) + " |" for row in cells)]) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description="对比两份手机基准 TSV 或两份原生任务 JSON，未知值不按零计算。")
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--scenario", help="两份原生 JSON 的显示标签；不验证它们来自同一道评测题")
    parser.add_argument("--format", choices=("markdown", "tsv"), default="markdown")
    parser.add_argument("--output", type=Path, help="保存表格；默认输出到 stdout")
    args = parser.parse_args(argv)
    try:
        if args.output is not None:
            require(args.output.resolve() not in (args.before.resolve(), args.after.resolve()), "output_is_input")
            if args.output.exists():
                require(not any(args.output.samefile(path) for path in (args.before, args.after)), "output_is_input")
        before, after = load(args.before, args.scenario), load(args.after, args.scenario)
        result = render(compare(before, after), before.kind, args.format)
        if args.output is None:
            sys.stdout.write(result)
        else:
            args.output.write_text(result, encoding="utf-8")
        return 0
    except Invalid as error:
        print(f"invalid: {error}", file=sys.stderr)
    except OSError:
        print("invalid: io_error", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
