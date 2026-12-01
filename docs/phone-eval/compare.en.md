# Comparing phone-control counters

`tooling/phone_compare.py` uses the Python standard library to compare two synthetic-device benchmark reports or two native-task JSON exports from the developer entry. It produces before, after, delta, and percentage columns for each scenario and metric. It does not write evaluation run logs.

## Usage

Run from the repository root. The output directory must already exist. Omit `--output` to write to standard output.

```sh
# Main reports: benchmark-v1 and benchmark-v2 may be compared with each other.
python3 tooling/phone_compare.py before.tsv after.tsv --output comparison.md

# Event buckets: compare only with another event-bucket report.
python3 tooling/phone_compare.py before-events.tsv after-events.tsv --format tsv --output event-comparison.tsv

# Native tasks: each file represents one native_task window.
python3 tooling/phone_compare.py before.json after.json --scenario search-results --output native-comparison.md

# Lightweight contract tests; all inputs are synthetic.
python3 -B -m unittest discover -s tooling -p 'test_phone_compare.py' -v
```

Native exports contain no evaluation case, device configuration, model configuration, or build version. `--scenario` only supplies a display label for both exports, defaulting to `task`; it does not prove that the files represent the same case. First check the task, initial state, device API, backend, main/background display, model configuration, and confirmation procedure. Different configurations cannot establish the causal effect of a code change. Native `completed=true` means that the native window ended; evaluation postconditions still determine task success.

## Supported inputs

| Kind | First line or version | Alignment key | Numeric columns |
|---|---|---|---|
| Synthetic main report v1 | `# phone-device-benchmark-v1` | `scenario` | `model_calls, screen_reads, wait_ms, output_chars, user_wait_ms, elapsed_ms, confirmations` |
| Synthetic main report v2 | `# phone-device-benchmark-v2` | `scenario` | v1 columns, then `capture_nodes, dispatches, handoffs, ocr_calls, events, wait_events, noise_events` |
| Synthetic event report | `# phone-device-benchmark-events-v1` | `scenario, bucket_start_ms, event_type` | `events, wait_events, noise_events` |
| Native JSON | `schema_version=1`, `source=runtime_counter`, `completed=true`, `elapsed_scope=native_task` | Operator-supplied label | Existing exported counters and times, with unknown values preserved |

TSV columns must appear in the complete order defined by their version. Blank lines and explanatory lines starting with `#` are ignored; the version line is mandatory. Common v1/v2 columns can be compared, while new columns absent from v1 are `unknown`. Unknown versions, unknown columns, and missing columns are rejected instead of shifting numeric values between metrics. Main reports may be compared across the two versions. Main reports, event reports, and native JSON cannot be mixed.

Each input is bounded to 16 MiB and must be UTF-8. Counters are nonnegative integers up to `2^53-1`; unknown native values are `null`. Duplicate JSON keys, nonfinite values, booleans used as integers, duplicate scenarios/event buckets, and unfinished native windows are rejected. Errors use fixed codes without echoing input content and exit with status 2. Both inputs are validated before writing output; the output path cannot be either input path.

### Scope of synthetic counters

`model_calls` counts model rounds declared by the deterministic script, currently one tool call per round. It does not count physical provider requests. `screen_reads` counts simulated captures, `wait_ms` and `elapsed_ms` use the injected fake clock, and `output_chars` counts UTF-16 code units in tool output. `user_wait_ms` is the scripted human delay.

The v2 `capture_nodes` counter totals node visits across trees returned by simulated capture; it is not an Android capture-performance measurement. `ocr_calls` covers only the pure OCR boundary processing synthetic recognition results, not device OCR execution. `dispatches`, `handoffs`, and event counts also come from the simulated driver.

Event reports use 1000ms virtual-time buckets relative to each scenario's start. Allowed types are `content_changed`, `window_changed`, and `text_changed`. `wait_events` counts events delivered through `clock.waitFor`; `noise_events` comes from fixture labels. Each is bounded by `events`, and they may overlap. Only nonzero delivered buckets are stored, with no complete coverage manifest for every scenario. A missing bucket therefore remains `missing`, rather than becoming zero. An event may simply move to another bucket, so a reduction in one bucket does not establish a reduction in the total.

### Scope of native fields

The current Dart producer exports all four model totals as `null`: durable `engine_attempt` records do not correspond one-to-one with physical requests. Preflight failure can send no request, while an adapter retry can send several. The comparator does not count the `model_requests` array or add reported attempt usage into an unsupported complete total. If a future producer supplies complete counts, numeric `metrics` values are compared unchanged. Cached input remains a subset of input, rather than being added to `input_tokens` again.

| Comparison column | Source and missing-data handling |
|---|---|
| `model_calls`, `input_tokens`, `output_tokens`, `cached_input_tokens` | Only the matching top-level `metrics` values; `null` remains unknown |
| `tool_calls` | Native total call count, retained even if call details are capped |
| `output_chars` | Sum of `calls[].response_chars` only with complete call details; otherwise unknown |
| `elapsed_ms` | Monotonic native-task window duration, not the complete evaluation-case duration |
| `phone_ms` | Union of tool-call intervals, excluding their intersection with human waits |
| `user_wait_ms` | Union of human-wait intervals within the native window |
| `model_engine_ms` | Native-window remainder after the preceding two parts, including engine/scheduling work; not model-service time |
| `screen_reads`, `wait_ms` | Always unknown because this export lacks complete evidence; never guessed from `phone_ms` or step prefixes |

With `calls_truncated=true`, `output_chars`, `phone_ms`, and `model_engine_ms` are unknown. `waits_truncated=true` denotes incomplete wait evidence, including a cap, out-of-order observations, or a missing start. All three time partitions then remain unknown, while `elapsed_ms` may still be compared. When all three partitions are known, they must sum to `elapsed_ms`.

`engine_model_ms` uses the engine event clock and covers logical-turn intervals; it is excluded from native timing comparisons. The script makes no automatic misoperation or main-display-interruption claim. Those metrics still require the evaluation recorder's manual evidence.

## Reading the output

Delta is `after − before`, so reductions are negative. A delta requires known numbers on both sides. Percentage is `100 × (after − before) / before`, rounded to two decimal places using decimal half-up rounding. A zero baseline produces `unknown`, including zero to zero.

- `unknown`: the metric lacks evidence or is unavailable in this export; it is not zero.
- `missing`: this side has no matching scenario or event bucket; no paired delta is calculated.
- `+0`: both sides contain the same known value.

Rows sort by scenario, then by numeric bucket start and event type for event reports. Markdown is intended for reading; TSV starts with `# phone-counter-comparison-v1` and identifies the `source` kind. The script does not aggregate incompatible scenarios, generate success rates, or infer safety or real-device speedups from counter changes. Review actual comparisons alongside the corresponding builds' complete evaluation postconditions and device evidence.
