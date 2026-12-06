# Plan grouping: why the first script removed only six roundtrips

[中文](plan-roundtrips.md) · [Original individual/batched comparison](plan-benchmark.en.md)

The original 58→52 result follows from script grouping: 11 tap/type steps became five run requests, while 47 steps remained separate requests. The old strategy accepted only tap/type without occurrence and split at intermediate response checks, expected errors or different thinkMs values. Twenty of 25 scenarios never attempted run; four already needed only one request. An unattempted route is not evidence of a failed locator, a timeout or a necessary extra model turn.

The old strategy remains reproducible. The additional `READS_AND_ACTIONS` strategy maps an ordinary screen with no arguments to read, duplicate-label occurrence to index, and the script's scrollable-list marker to a list-role scroll. It preserves every scenario, transition, input, gate decision, assertion and delay. It never crosses an intermediate expect, expectInOrder or expectError and cannot access DeviceFrame or future screens. A step that must expose a transient response is explicitly marked `intermediateResponse` and retains its original single-tool request boundary. The marker only affects grouping; tool arguments, targets and assertions stay unchanged.

## Three executed routes on one runtime

This pass merges main `c7a1af4e0be7bfa03f55b21ce4b8ee023d1d8e35`; its phone production sources match the actual fast-main commit `2301d3a6848e6acd1d53065195f27724dca65391`. The fake driver now carries MainScreenDriver's RuntimeWait conditions, remaining budget, pre-dispatch baseline and wait receipts, while retaining `fullResultScreen`. All three routes use the same production classes and driver and actually complete 25 scenarios each. Every value below comes from this pass's CLI output.

| Metric | Original individual | Conservative run | Run including read |
|---|---:|---:|---:|
| Fake-model requests | 58 | 52 | 41 |
| Returned-body UTF-16 code units | 10,513 | 9,383 | 7,558 |
| Virtual elapsed, ms | 26,355 | 25,180 | 22,960 |
| Captures | 164 | 169 | 165 |
| Pure wait, ms | 9,575 | 9,575 | 9,575 |
| Captured node visits | 1,157 | 1,192 | 1,164 |
| User time, ms | 3,500 | 3,500 | 3,500 |
| Action dispatches | 28 | 28 | 28 |
| Confirmations | 16 | 16 | 16 |
| Handoffs | 3 | 3 | 3 |
| Pure OCR boundary calls | 2 | 2 | 2 |

The historical 540d/a76 character totals were `10917 / 9661 / 7358`, preserved in the [fixed 36f29cb0 resources](https://github.com/ccch1mneyyy/dsh-Go/tree/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone). Main [#2461](https://github.com/ccch1mneyyy/dsh-Go/pull/2461) removes eight spaces around each screen header's separators. The earlier c22 rerun produced `10485 / 9277 / 7070`, reductions of `432 / 384 / 288`, preserved in the [fixed f0659847 resources](https://github.com/ccch1mneyyy/dsh-Go/tree/f06598472460f2afce5643418c1f3b55655d004c/app/android/app/src/test/resources/phone).

The earlier complete-screen correction produced `10485 / 9355 / 7330`, preserved in the [fixed f2a8dcd0 resources](https://github.com/ccch1mneyyy/dsh-Go/tree/f2a8dcd0a905d12150f44ff8e9e0beae6a08d428/app/android/app/src/test/resources/phone). This pass restores the real background marker and spaced header in two background scenarios, adding 14 characters each and 28 per route. Only the header changes; trees and body rows remain unchanged. Earlier header and complete-screen corrections are not grouping benefits.

The complete wait contract also exposes an error in the old 40-request route: slow-navigation's read/tap plan actually returns TIMEOUT at step 2 with Loading still visible, and the original `receive` rejects it immediately. The old fake driver failed to report the wait outcome and hid this failure. The old 40-request report remains a historical artifact, not evidence of equivalent completion. The corrected script issues screen, tap and screen separately. Tap must still be a non-error response containing Loading; the final read must still show Search results after the original 500 ms think interval. The 2300 ms device transition, dispatch count, assertions and timeout budget are unchanged. Tap is not retried, and timeout is not converted to success.

The new grouping places 29 original steps in 12 run requests, leaving 29 separate requests: 41 actual calls. Eleven scenarios save one request relative to conservative run, and the total is 17 below individual requests. All three reports retain 28 dispatches, 16 confirmations, three handoffs and 3500 ms user time. Original action-queue, confirmation/handoff completion and per-response assertions execute. JUnit still contains the per-item comparisons of confirmation text/options and handoff reasons/timeouts; this pass has no new local pass for that suite.

Relative to individual requests, virtual elapsed changes by `−17×200 + 1×5 = −3395 ms`. Relative to conservative run, it changes by `−11×200 − 4×5 = −2220 ms`. These identities use executed request and capture counts; pure waiting is unchanged. The 200 ms think interval and 5 ms capture are fixture inputs, with no measurement of real model speed, cost or Android latency.

Returned characters mean actual `ToolOutput.text.length`: UTF-16 code units in the tool body delivered to the model. They exclude emitted plans/arguments, MCP envelopes and images, and are not tokens. The tables retain all 14 existing count columns. Each route delivered 30 events, 30 during waiting and one fixture-noise event. This change adds no event-bucket or per-capture-duration deliverable.

## Each scenario and its remaining boundaries

The reasons below come from actual planner branches and execution assertions. Retained boundaries are explicit choices of the current script; 41 is not a proof of the minimum number of roundtrips. The three expected refusals, collection output, handoff and intermediate format assertions remain separate, without claiming that the interpreter cannot support further grouping.

| Scenario | Individual | Old run | New run | Why the old requests stayed separate | New route and preserved checks |
|---|---:|---:|---:|---|---|
| background-collect-one | 2 | 2 | 2 | Background screen and collect were outside the whitelist. | Both retain the original background and collection-output contracts. |
| background-read | 1 | 1 | 1 | Already one background read. | One request; no adjacent steps. |
| cold-start-popup | 3 | 2 | 2 | Separate open, then two taps already batched. | The advertisement assertion remains between open and the two-tap run. |
| collect-repeat-stop | 2 | 2 | 2 | Screen and collect were both excluded. | Collection contents, page count and repeated-page stop text are still checked. |
| collect-until | 2 | 2 | 2 | Screen and collect were both excluded. | Preserves until and cross-page order. The fixed 2301/c7 runtime used for this table lacked plan collect.until; see the [collection comparison](collect-until-benchmark.en.md) for later support and public-result verification. |
| continuous-feed | 2 | 2 | 1 | Screen and scroll were both excluded. | One request containing read and a list-role scroll. |
| draft-save | 3 | 2 | 1 | Separate screen before the existing type/tap plan. | The ordinary read joins the existing two-action plan. |
| duplicate-buttons | 2 | 2 | 1 | Screen excluded; occurrence=1 unsupported. | Read plus Details/index=1; actual dispatch still verifies details_b. |
| form-submit | 4 | 2 | 1 | Separate screen before the existing three-action plan. | One read/two-type/tap request; the final screen must still contain Completed. |
| gate-delete-denied | 2 | 2 | 2 | Screen excluded; expected errors split batches. | This strategy still separates expected refusal and retains its gate and zero dispatch. |
| gate-send-denied | 2 | 2 | 2 | Screen excluded; expected errors split batches. | This strategy still separates expected refusal and retains its gate and zero dispatch. |
| keyboard-obscures | 4 | 4 | 3 | Screen/key excluded; keyboard shown/hidden each have assertions. | Checks shown after read/type, hidden after key, then performs the final tap. |
| login-code-refused-handoff | 3 | 3 | 3 | Expected sensitive refusal; screen/handoff excluded. | Still reads, verifies refusal and hands over in separate requests. |
| login-wall-handoff | 2 | 2 | 2 | Screen/handoff excluded; login-screen assertion present. | Checks the login screen before handoff; handoff is not a plan action. |
| mid-task-confirmation | 3 | 2 | 1 | Separate screen before the existing two-tap plan. | Read joins the plan; confirmation content, decision and user time are preserved. |
| paged-list | 4 | 4 | 3 | Screen/scroll excluded; each page has an assertion. | The first read/scroll is batched; later scrolls still check Pages 3 and 4 separately. |
| read-order | 1 | 1 | 1 | Already one read with ordering checks. | One request; no adjacent steps. |
| read-shelf | 1 | 1 | 1 | Already one read. | One request; no adjacent steps. |
| search-results | 3 | 2 | 1 | Separate screen before the existing tap/type plan. | Read joins the plan; text, submit and result checks are unchanged. |
| slow-navigation | 3 | 3 | 3 | Screen excluded; intermediate Loading check and final 500 ms think time. | Read/tap times out under the complete wait contract; the explicit transient-response boundary retains three separate requests. |
| toggle-setting | 2 | 2 | 1 | Screen excluded, followed by one tap. | Read/tap batched; the final switch-state check remains. |
| visual-empty-handoff | 2 | 2 | 2 | Image=false screen/handoff excluded. | Keeps visual-unavailable and handoff assertions without dropping the image option. |
| visual-text-fallback | 1 | 1 | 1 | Already one visual-fallback read. | One request; OCR contents and order are retained. |
| web-filter | 2 | 2 | 1 | Screen excluded, followed by one tap. | Read/tap batched; count and ordering checks remain. |
| web-page-two | 2 | 2 | 1 | Screen excluded, followed by one tap. | Read/tap batched; the W4：42g check remains. |

The duplicate-target mapping is verified only for these executed inputs. The original model searches returned text with contains, while native literal selectors match exact text; these rules are not claimed to be equivalent in general. Here both actual labels are Details, index=1 resolves to the original transition's `details_b`, and the driver verifies its full viewId at dispatch. The final screen must also contain South details. Scrolls must likewise reach the original list viewId, while form input text, submit flags and action order remain individually checked.

slow-navigation's transient-response marker comes from the original script requirement, not a scenario-ID test or future device state. It still checks Loading after a separate tap request and waits its final 500 ms think interval before reading Search results; it is not flattened to 200 ms. paged-list still checks Pages 2, 3 and 4 separately. keyboard-obscures still checks shown, hidden, then Done. Original collect contents, page counts, until and ordering checks are not replaced by a final-screen-only check.

## Completion and verification scope

`PhoneBenchmarkFixture` only extracts the original environment, clock, driver, gate and finish checks for reuse by model transports. It changes no production behavior. Expanded requests must equal the original ModelStep sequence. Every successful run needs a real nativePlanResult, DONE, the complete step count and all completed receipts. Every request still ends with the original isError/expect/expectInOrder checks, followed by complete action-queue, confirmation and handoff checks.

A separate fault control changes form-submit's final device frame back to the initial form while allowing every action to dispatch. The run must fail for missing Completed instead of returning a BenchmarkRow. That faulty device is not in the 25-scenario report. Additional real-interpreter checks verify read/type/type/tap, read/tap(index=1) and read/scroll(list), including the final original assertions.

The public-result regression still uses toggle-setting: a read/tap plan must return the unchanged final-screen row `Fixture detail 1`. Two new behavior regressions require the native read/tap route to report TIMEOUT for its unfinished action and require the same slow-navigation inputs, under a different scenario name, to return screen, tap(Loading) and screen(Search results) with exactly one dispatch. Neither test asserts private fields or implementation structure.

Both the 53-input full build and the 11-input benchmark/test overlay build were terminated by SIGKILL without a source diagnostic. A materially smaller compile of the five CLI implementation sources then succeeded with Kotlin 2.2.20 and a 192 MiB heap. These classes overlay the successful fresh S24 production jar from this pass. All 41 required real production inputs match this slice byte-for-byte; the two explicit Android-free supports are the same unused skill-draft boundary and Reasons, whose only difference is a trailing blank line. An old runtime is not substituted for current source. Actual class-loading logs confirm the production and benchmark origins.

The same implementation overlay first restores the original planner classes and actually reproduces TIMEOUT, then executes the corrected three routes with 25 scenarios each, plus the old-wait-policy and event-resource CLIs. Every golden is taken from those actual reports. The two new JUnit tests and the original 28 were not run locally in this pass; historical 28- or 47-test results are not treated as passes for this head. Normal Gradle/CI still needs to run these behavior tests. Android/Flutter, the OCR recognizer, skill persistence and real providers were also not run.

## Replaying and files

With the repository's normal Android JVM environment:

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.*' \
  -x :app:compileFlutterBuildArm64Debug
cd ../..
```

Tests write `app/build/reports/phone-benchmark/read-plan-runtime.tsv` and compare it byte-for-byte with the new [read-plan resource](../../app/android/app/src/test/resources/phone/benchmark-read-plan-runtime.tsv). The existing JVM CI job discovers the class, and its TSV artifact wildcard includes the new report. The [individual](../../app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv), [conservative-plan](../../app/android/app/src/test/resources/phone/benchmark-plan-runtime.tsv), read-plan and old-wait-policy summary resources are refreshed from actual output, without hand-entered counts. All three event resources remain byte-identical.

The compiled `PhoneDeviceBenchmarksKt` main accepts `--runtime`, `--runtime --plans` and `--runtime --read-plans` for the three routes. The two plan strategies are mutually exclusive. These commands emit actual reports without overwriting resources.

```bash
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime.tsv app/build/reports/phone-benchmark/read-plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/single-to-read-plan.tsv
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/plan-runtime.tsv app/build/reports/phone-benchmark/read-plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/conservative-to-read-plan.tsv
```

If production formatting or runtime changes later, rerun all three routes on that same version; formatting differences must not be attributed to script grouping. Historical waiter-version differences remain separate as described in the [original comparison](plan-benchmark.en.md#versions-and-three-resource-groups).
