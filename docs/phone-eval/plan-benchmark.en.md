# The same 25 tasks: individual requests and batched run plans

[中文](plan-benchmark.md) · [Historical wait comparison](wait-benchmark.en.md) · [Counter definitions](benchmark.en.md) · [Comparison tool](compare.en.md)

[Per-scenario causes and the expanded-script replay](plan-roundtrips.en.md)

The numbers and 47-test validation below belong to the fixed historical a76 version; read its resources from the [36f29cb0 snapshot](https://github.com/ccch1mneyyy/dsh-Go/tree/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone). The [grouping report](plan-roundtrips.en.md) contains the fresh three-route replay on current main.

This comparison runs the same 25 tasks through the same production `PhoneCore`, `PhoneInterpreter`, waiter and device fixture. Only the fake model's request strategy changes. One `run` request can contain several actions, and the model counter increments at the actual request generation entry point. Reported `model_calls` values are never assigned in advance or rewritten.

After `run` merged into main `a76cbcdc8fe82133811e5fe99ede57ad6edaa1a8`, its actual production sources were compiled again and both request strategies executed all 25 scenarios. The three requested columns and all 14 metrics below come from this new execution. Both summary files happen to match the earlier fixed-e042 results byte-for-byte; historical tables did not substitute for this run. Every compiled production input matches that main commit exactly, using the same request controller and device fixtures.

## Executed counters

Actual execution of all 25 scenarios produced 58→52 fake-model requests: six fewer requests across five batched scenarios, while the other 20 retained their requests. Captures increased by five and pure waiting remained 9575 ms. All 28 dispatches, 16 confirmations, three handoffs and 3500 ms of user time were preserved. Confirmation text/options and handoff reasons/timeouts also matched; only the identity of each independent task owner was removed from prompt comparisons.

| Metric | Current Core, individual | Same Core, batched | After−before |
|---|---:|---:|---:|
| Fake-model requests | 58 | 52 | -6 |
| Captures | 164 | 169 | +5 |
| Pure wait, ms | 9,575 | 9,575 | +0 |
| UTF-16 characters | 10,917 | 9,661 | -1,256 |
| User time, ms | 3,500 | 3,500 | +0 |
| Virtual elapsed, ms | 26,355 | 25,180 | -1,175 |
| Confirmations | 16 | 16 | +0 |
| Captured node visits | 1,157 | 1,192 | +35 |
| Action dispatches | 28 | 28 | +0 |
| Handoffs | 3 | 3 | +0 |
| Pure OCR boundary calls | 2 | 2 | +0 |
| Delivered events | 30 | 30 | +0 |
| Events during waits | 30 | 30 | +0 |
| Delivered fixture-noise events | 1 | 1 | +0 |

The −1175 ms virtual elapsed difference is exactly `−6×200 + 5×5`: six fewer fake-model think intervals plus five additional captures. Pure waiting, user time and dispatch counts did not improve. These inputs cannot estimate real model latency, cost or device speed. Raw tables: [current individual requests](https://github.com/ccch1mneyyy/dsh-Go/blob/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv) and [batched plans](https://github.com/ccch1mneyyy/dsh-Go/blob/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone/benchmark-plan-runtime.tsv).

### Per scenario: individual→batched

| Scenario | Requests | Captures | Pure wait, ms | UTF-16 characters | Virtual elapsed, ms |
|---|---:|---:|---:|---:|---:|
| background-collect-one | 2→2 | 1→1 | 0→0 | 303→303 | 405→405 |
| background-read | 1→1 | 1→1 | 0→0 | 190→190 | 205→205 |
| cold-start-popup | 3→2 | 14→15 | 1320→1320 | 623→396 | 2050→1855 |
| collect-repeat-stop | 2→2 | 9→9 | 1640→1640 | 498→498 | 2125→2125 |
| collect-until | 2→2 | 9→9 | 840→840 | 678→678 | 1325→1325 |
| continuous-feed | 2→2 | 6→6 | 170→170 | 401→401 | 620→620 |
| draft-save | 3→2 | 11→12 | 350→350 | 618→378 | 1045→850 |
| duplicate-buttons | 2→2 | 6→6 | 175→175 | 393→393 | 625→625 |
| form-submit | 4→2 | 16→17 | 525→525 | 738→375 | 1465→1070 |
| gate-delete-denied | 2→2 | 2→2 | 0→0 | 199→199 | 710→710 |
| gate-send-denied | 2→2 | 2→2 | 0→0 | 208→208 | 810→810 |
| keyboard-obscures | 4→4 | 14→14 | 720→720 | 776→776 | 1650→1650 |
| login-code-refused-handoff | 3→3 | 3→3 | 0→0 | 461→461 | 1315→1315 |
| login-wall-handoff | 2→2 | 2→2 | 0→0 | 423→423 | 1310→1310 |
| mid-task-confirmation | 3→2 | 11→12 | 545→545 | 481→298 | 1940→1745 |
| paged-list | 4→4 | 16→16 | 525→525 | 829→829 | 1465→1465 |
| read-order | 1→1 | 1→1 | 0→0 | 157→157 | 205→205 |
| read-shelf | 1→1 | 1→1 | 0→0 | 190→190 | 205→205 |
| search-results | 3→2 | 11→12 | 350→350 | 620→377 | 1045→850 |
| slow-navigation | 3→3 | 8→8 | 1970→1970 | 509→509 | 2930→2930 |
| toggle-setting | 2→2 | 5→5 | 100→100 | 322→322 | 545→545 |
| visual-empty-handoff | 2→2 | 2→2 | 0→0 | 357→357 | 910→910 |
| visual-text-fallback | 1→1 | 1→1 | 0→0 | 289→289 | 205→205 |
| web-filter | 2→2 | 6→6 | 175→175 | 343→343 | 625→625 |
| web-page-two | 2→2 | 6→6 | 170→170 | 311→311 | 620→620 |

### Refusal controls: confirmation with no dispatch

These two additional controls deliberately wrap a single sensitive action in run. Both actual results are DENIED at stopped_at=1. Each still asks once, passes the original refusal-text assertion and dispatches nothing. Request counts do not decrease and each adds a capture. They are excluded from the 25-scenario totals.

| Scenario | Requests | Captures | User time, ms | Characters | Virtual elapsed, ms |
|---|---:|---:|---:|---:|---:|
| gate-delete-denied | 2→2 | 2→3 | 300→300 | 199→461 | 710→715 |
| gate-send-denied | 2→2 | 2→3 | 400→400 | 208→479 | 810→815 |

Both groups delivered 30 events, including 30 during waits and one fixture-noise event. No noise-reduction claim follows. Event buckets can move with request timing, and CI preserves their complete differences.

## Versions and three resource groups

| Group | Fixed source | Resources |
|---|---|---|
| Historical wait comparison | [S08 fixed commit b4870a01](https://github.com/ccch1mneyyy/dsh-Go/tree/b4870a01768e46016852cb8c54b162a70755e24e/app/android/app/src/test/resources/phone) | That commit's `benchmark-baseline.tsv`, `benchmark-events-baseline.tsv`, `benchmark-runtime.tsv`, `benchmark-runtime-events.tsv` |
| Current Core, individual requests | main `a76cbcdc8fe82133811e5fe99ede57ad6edaa1a8`, the same 25 scenarios; byte-identical to the original e042 results | `benchmark-core-baseline.tsv` / `benchmark-core-baseline-events.tsv`, and `benchmark-core-runtime.tsv` / `benchmark-core-runtime-events.tsv` |
| Current Core, batched requests | The same a76cbcdc main, runtime wait policy and driver | `benchmark-plan-runtime.tsv` / `benchmark-plan-runtime-events.tsv` |

Files live in `app/android/app/src/test/resources/phone/` at their respective commits. Read the four historical tables at the fixed S08 commit. Main has already updated the cold-start records in its resources with the same names; this branch preserves those main-branch files. Current regressions use separately named goldens without relabeling the historical source. After S08, Core moved launch waiting from `env.sleep` to production `awaitRuntime`. The current individual-request group must expose that version change before being compared with batching on the same version. Subtracting the historical S08 table from the new batched table cannot attribute the entire difference to batching.

Comparing historical and current individual-request tables for both wait policies changes only cold-start-popup. In the runtime group, historical→current individual→batched captures are `11→14→15`, pure waits are `1550→1320→1320` ms, and virtual elapsed times are `2265→2050→1855` ms. The first −215 ms comes from the launch-wait entry-point change. Only the second −195 ms is the request-grouping difference on one production version. Historical and current individual-request counters for the other 24 scenarios are unchanged.

The plan lifecycle completion object added in e042 also runs in the current production path. This fixture does not call the skill resolver and uses the default empty `PhoneEnv.recordPlanRun`; plain plans have no skill invocation attached. Skill persistence, native registry queueing and learning writes are outside this benchmark.

## Grouping and preserved checks

The default `ACTIONS_ONLY` strategy in `PhonePlanRequests` combines only consecutive tap/type steps with no intermediate `expect`, `expectInOrder` or expected-error assertion. Expanding requests must reproduce the complete original step list. The last step still goes through the original `ScriptedPhoneModel.receive`. A successful plan must also contain an actual `nativePlanResult`, a DONE outcome, all expected steps and complete receipts.

Each request still consumes its scripted fake-model think time. Grouping requires identical think times for the constituent steps and charges it once per request; all actions eligible here use 200 ms. The script's 500 ms slow-page observation remains a separate request.

Selectors use literals from the original model script, without reading future `DeviceFrame` values or carrying old screen numbers across screens. The draft script's `输入框 草稿` visible role and label become `role=input, text=草稿`. Input text and submit arguments are unchanged. The production interpreter resolves each target against its current observation, while the device fixture still verifies view IDs, inputs, submit flags, keys and action order.

Keyboard visibility, Loading, page-by-page lists, explicit duplicate-target occurrences, denied confirmations, handoff and collect keep their original requests. Every original confirmation/refusal decision, user delay, goal assertion and device transition remains active. Request reduction does not remove intermediate checks or treat a tool return as a user's postcondition verification.

## Interpreting time and counters

`model_calls` counts requests emitted by the fake model, each invoking production `PhoneCore.call` once. It is not the number of physical provider requests. `output_chars` measures actual `ToolOutput.text.length`: the tool response body returned to the model, in UTF-16 code units. It excludes model-emitted plan or argument JSON, MCP envelopes and image bytes, and is not a token count. Every capture advances the clock by 5 ms; dispatch and model durations are fixture inputs as well. They do not measure real-device speed.

Each scenario checks the same accounting identity:

\[
E = \sum_{r\in R} \mathrm{think}_r + \sum_{a\in A}\mathrm{dispatch}_a + 5C + W + U.
\]

C is the actual capture count, W is pure waiting accumulated by `BenchmarkClock.waitFor`, and U is user time advanced by the actual confirmation/handoff paths. `RuntimeWaiter` returns an interval that includes captures, so it must not be added again to W. This driver does not provide complete `withRuntimeWait` stage accounting; default native step wait_ms values are not used in the table.

Event reports continue to record synthetic events actually delivered in 1000 ms buckets. Fewer requests can change the observation window and delivery times. An event not delivered before task completion is not evidence that noise was removed. All scenarios retain the original event queues and fixture noise labels.

## Running and reports

A fresh Android-free JVM compilation of fixed main a76cbcdc passed 47 tests. Six direct-execution reports, JUnit reports and current resources matched byte-for-byte; five actual comparison-tool invocations also passed. Separate comparisons of original e042 versus this main produced zero changes in every metric for both request strategies. Full Gradle/Flutter and real-device runs were not performed. The entry point below is for the repository's normal Android JVM environment.

With the normal Android JVM environment:

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.*' \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaiterTest' \
  -x :app:compileFlutterBuildArm64Debug
cd ../..
```

The three current groups write reports under repository-root `app/build/reports/phone-benchmark/`: `core-baseline.tsv`, `core-runtime.tsv`, `plan-runtime.tsv` and the corresponding `-events.tsv` files. Tests write actual results before comparing them byte-for-byte with six current resource files. Additional `plan-refusal-single.tsv` / `plan-refusal-run.tsv` files preserve two single-action run refusal controls; they are excluded from the 25-scenario totals.

CI uses the same comparison tool to produce current wait-policy, request-strategy and refusal-control differences, then uploads all TSV files. To compare request strategies separately:

```bash
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime.tsv app/build/reports/phone-benchmark/plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/plan-comparison.tsv
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime-events.tsv app/build/reports/phone-benchmark/plan-runtime-events.tsv --format tsv --output app/build/reports/phone-benchmark/plan-event-comparison.tsv
```

The Kotlin main accepts `--runtime` for current individual requests and `--runtime --plans` for batching. Add `--events` for the event table. With no flags it runs current Core with the baseline wait adapter. These commands only emit reports; they do not rewrite resources or historical S08 tables at the fixed commit.
