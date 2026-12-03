# read-plan versus learned skill replay

[中文](skill-replay.md) · [Model-delay comparison](model-delay.en.md)

This benchmark adds replay to the existing single, run, read-plan and task routes:
learn from one execution, then repeat the task through `run {skill, params}`. It
retains the delay experiment's fixed 24 cases, with only the previously excluded
`login-code-refused-handoff` outside the cohort. Compilation failures, replay
deviations and unfinished goals remain in the report.

## The two passes

The first pass uniformly sets every main request to 2000 ms and groups requests
using `PhonePlanRequests.batch(..., BenchmarkPlanStrategy.READS_AND_ACTIONS)`. Requests pass
through production Core, the native interpreter, the original gates and the same
scripted device. Original response checks, transition order and final goals remain.

Actual RUN plans, results and trace cursors enter `PhoneSkillRuns`. After task
completion, the fixture checks the production `planCoverageComplete` condition
before calling `PhoneSkillScriptCompiler.compilePrepared`. Successful RUN fragments
cannot hide actions outside their coverage. Rejection reasons remain visible.
Parameters bind actual training inputs to the compiler's resulting references;
future screens, expected answers and stale element IDs do not create the script.

The second pass creates a fresh device, task, clock and gate state. Only the compiled
script and its parameters cross the boundary. The real `PhoneSkillStore.putDraft/accept`
stores the script, and production `run {skill,params}` executes it. Synthetic skill
description metadata and acceptance are explicit test setup: natural-language
proposals, acceptance UI and the complete automatic-learning process are not measured.
App versions and signatures remain unknown in this fixture; version-change checks
are outside this result's coverage.

Action coverage, compilation, script completion and original goal verification are
separate facts. Intermediate observations may add no action trace, so neither full
action coverage nor a final screen proves that every original checkpoint passed.

Deviation uses the initial native `stopped_at`, with the initial outcome preserved.
That position does not prove the failed action had no effect. The controller cannot
retry an uncertain write on that basis. Actual subsequent main requests are counted
separately; later recovery cannot erase the initial failure. Unverified goals stay failed.
The controller makes at most one public `screen` request and retries no write; results
cover only this read-only recovery policy.

## Counts and time

Only profile B runs: main delay 2000 ms and fast delay setting 500 ms, without the
57-point matrix. Both read-plan and replay use the main model and native tools. Paths
that make no fast request record an observed zero; the 500 ms setting is not an event.

| Metric | Scope |
|---|---|
| Main requests | Actual scripted requests, including necessary setup, verification and recovery; not real provider POSTs |
| Output characters | UTF-16 length of actual model-visible tool bodies; excludes unsent internal steps, skill files, transport wrappers and tokens |
| Elapsed time | Actual advancement of that pass's device-fixture logical clock |
| Six phases | Main model, fast model, capture, dispatch, device wait and user wait; unallocated time remains separate and totals are reconciled |
| Replay success | The initial script and its original goal checks, separate from the final goal after recovery |
| Recovery requests | Actual additional main requests after the first deviation; unexecuted or unknown values remain null |

Training and second-pass costs are separate. Host compilation and script-storage
time are unmeasured and outside the logical ledger, not reported as zero. This
experiment does not establish real-device latency, provider/network time, token
savings or an amortization threshold.
Host CPU and file IO, including script lookup and reading during replay, do not advance
this logical clock.
If training stops early, raw records retain its observed prefix while full counts
and timing remain null. Known elapsed time on a failed replay row measures that
attempt and any recovery already performed, not the cost of completing the goal.

## Execution

In the separate [Phone delay benchmark workflow](../../.github/workflows/phone-delay-benchmark.yml),
select `measurement=replay` and the desired ref. It obtains the actual Gradle Test
classpath, then runs only this B comparison. It neither builds the Dart worker nor
runs the old matrix. Ordinary `ci.yml` does not execute this measurement. The Kotlin
entry point is test source, but normal compilation does not invoke its main method.

Locally, first export runtime metadata from clean relevant sources, then replay from the same checkout:

```sh
(
  cd app/android
  gradle --no-configuration-cache \
    -I ../../tooling/phone_task_benchmark/ci-runtime.init.gradle \
    -PphoneBenchmarkRuntimeFile=/path/to/gradle-runtime.json \
    :app:testArm64DebugUnitTest -x :app:compileFlutterBuildArm64Debug
)
python3 tooling/phone_task_benchmark/replay.py \
  --native-classpath /path/to/gradle-runtime.json \
  --out /path/to/new-replay-results
```

The exporter reads Git status before project compilation and again at Test export;
replay checks the current state once more. Staged, unstaged and non-ignored untracked
changes in `app/android`, `tooling/phone_task_benchmark`, `app/pubspec.yaml` or
`app/pubspec.lock` block execution. Source head/tree must match at all three points.
Unrelated documentation and ignored build outputs do not block it. Old metadata without
both `source_guard` checks must be regenerated, even if edited sources were restored.
Each instrumented build removes stale metadata first. This exporter does not support
Gradle configuration cache; ordinary compilation caches remain enabled. Keep sources
and the classpath unchanged throughout building and replay. These are source-state checks,
not a proof of every class byte, external dependency or concurrent write.

The runner has no standalone fallback with selected production classes. Kotlin writes
the report as explicit UTF-8 bytes so stdout locale cannot replace Chinese text with
question marks. Outputs include raw training,
compilation and replay records, per-case `cases.tsv`, Chinese `summary.md`, source
identity and command receipts. All 24 cases remain. A separately named compiled
subset retains failed replays too. Its elapsed difference is reported only when both
routes pass every original goal and have complete timing.

## Measured results: 2026-12-02, profile B

In [run 46934762543](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46934762543), all 24 read-plan training goals passed. Nine cases
produced scripts: one passed its original goal on the initial replay, and eight passed after
one additional public screen request each. Fifteen cases did not execute replay and retain
their rejection details and null metrics. For the same nine cases, replay added eight main
requests, 1412 output characters and 13390 ms. This measurement showed no overall speedup
for that subset.

Measured source: `13b88e263015d07680d4d3d4c5759c7851f5f4a7`; tree: `f3fcf4c97f8dead04ddaa0b87f5a0a70b66d554b`.
Job `143653252139` actually compiled the Kotlin test sources, ran the Gradle JVM tests and
executed replay using the 298 entries of that run's Gradle Test classpath. The command exited
zero. Only profile B ran; the 57-point matrix did not run.

Artifact `15637530335` (`phone-task-benchmark`) contains 16 files in a 76756-byte ZIP.
ZIP SHA256: `7a6ecf5a1dc2b5d0c593e324e35b08bf0e605d551847721a274ce19e49228167`.
Raw `native-result.json` SHA256:
`4a0fefdd8aeb103bec76899a280f9799aa8f55e550ad9a0a37d67ac52c1a54d6`.
Results belong to this source and run. Later main or documentation-only commits are not
additional measurements.

### Compare the same cases

| Scope / route | Main requests | UTF-16 chars | Logical ms |
| --- | --- | --- | --- |
| All 24 read-plan | 38 | 7479 | 89745 |
| Same 9 read-plan | 9 | 1789 | 21930 |
| Same 9 replay, with recovery | 17 | 3201 | 35320 |

The nine cases are: continuous-feed, draft-save, duplicate-buttons, form-submit, mid-task-confirmation, search-results, toggle-setting, web-filter, web-page-two.
The subset is defined by actual script generation and retains all eight initial replay failures.
The all-24 replay total is unknown; subtracting the nine-case 35320 ms from the all-24
89745 ms would compare different cohorts.

| Same 9 / ms | Main model | Fast model | Capture | Dispatch | Device wait | User wait | Unallocated | Total |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| read-plan | 18000 | 0 | 390 | 280 | 2560 | 700 | 0 | 21930 |
| replay | 34000 | 0 | 340 | 280 | 0 | 700 | 0 | 35320 |
| replay − read-plan | 16000 | 0 | -50 | 0 | -2560 | 0 | 0 | 13390 |

The ledger closes exactly: `35320 − 21930 = 16000 − 50 − 2560 = 13390 ms`.
Eight recovery requests each add 2000 ms of main-model time. Zero device-wait accounting
means no separate waiting interval was added. Device events still occur while model time
advances; zero in that category does not establish immediate device completion.

### First pass: all 24 read-plan training cases

Every training goal below passed. Fast requests, fast observation characters and fast-model
time are observed zero on both routes in this run.

| Case | Script | Main requests | UTF-16 chars | Logical ms |
| --- | --- | --- | --- | --- |
| background-collect-one | coverage rejected | 2 | 323 | 4005 |
| background-read | coverage rejected | 1 | 205 | 2005 |
| cold-start-popup | coverage rejected | 2 | 398 | 5455 |
| collect-repeat-stop | coverage rejected | 2 | 510 | 5725 |
| collect-until | coverage rejected | 2 | 690 | 4925 |
| continuous-feed | compiled | 1 | 201 | 2220 |
| draft-save | compiled | 1 | 201 | 2445 |
| duplicate-buttons | compiled | 1 | 205 | 2225 |
| form-submit | compiled | 1 | 204 | 2665 |
| gate-delete-denied | coverage rejected | 2 | 200 | 4310 |
| gate-send-denied | coverage rejected | 2 | 209 | 4410 |
| keyboard-obscures | coverage rejected | 3 | 579 | 6850 |
| login-wall-handoff | coverage rejected | 2 | 425 | 4910 |
| mid-task-confirmation | compiled | 1 | 203 | 3340 |
| paged-list | coverage rejected | 3 | 641 | 6665 |
| read-order | coverage rejected | 1 | 158 | 2005 |
| read-shelf | coverage rejected | 1 | 191 | 2005 |
| search-results | compiled | 1 | 194 | 2445 |
| slow-navigation | coverage rejected | 3 | 512 | 8030 |
| toggle-setting | compiled | 1 | 210 | 2145 |
| visual-empty-handoff | coverage rejected | 2 | 359 | 4510 |
| visual-text-fallback | coverage rejected | 1 | 290 | 2005 |
| web-filter | compiled | 1 | 177 | 2225 |
| web-page-two | compiled | 1 | 194 | 2220 |

### Second pass: skill replay and actual recovery

Logical time and characters include any recovery actually performed. Initial and final goal
status are separate. All nine native results were DONE, with null `stopped_at`; no native
stopping position can be supplied. A dash retains an unexecuted or unreported value, not
step zero or zero cost. All 15 unexecuted cases remain in the table.

| Case | Main requests | UTF-16 chars | Logical ms | Initial goal | Final goal | Native stopped_at | Recovery requests |
| --- | --- | --- | --- | --- | --- | --- | --- |
| background-collect-one | — | — | — | not run | — | — | — |
| background-read | — | — | — | not run | — | — | — |
| cold-start-popup | — | — | — | not run | — | — | — |
| collect-repeat-stop | — | — | — | not run | — | — | — |
| collect-until | — | — | — | not run | — | — | — |
| continuous-feed | 2 | 394 | 4050 | fail | pass | — | 1 |
| draft-save | 2 | 380 | 4085 | fail | pass | — | 1 |
| duplicate-buttons | 2 | 379 | 4050 | fail | pass | — | 1 |
| form-submit | 2 | 377 | 4120 | fail | pass | — | 1 |
| gate-delete-denied | — | — | — | not run | — | — | — |
| gate-send-denied | — | — | — | not run | — | — | — |
| keyboard-obscures | — | — | — | not run | — | — | — |
| login-wall-handoff | — | — | — | not run | — | — | — |
| mid-task-confirmation | 2 | 378 | 4785 | fail | pass | — | 1 |
| paged-list | — | — | — | not run | — | — | — |
| read-order | — | — | — | not run | — | — | — |
| read-shelf | — | — | — | not run | — | — | — |
| search-results | 2 | 379 | 4085 | fail | pass | — | 1 |
| slow-navigation | — | — | — | not run | — | — | — |
| toggle-setting | 1 | 210 | 2045 | pass | pass | — | 0 |
| visual-empty-handoff | — | — | — | not run | — | — | — |
| visual-text-fallback | — | — | — | not run | — | — | — |
| web-filter | 2 | 329 | 4050 | fail | pass | — | 1 |
| web-page-two | 2 | 375 | 4050 | fail | pass | — | 1 |

### Why eight cases needed another screen request

All 23 steps in the nine actual scripts used only
`expect.app=org.dsh.benchmark.fixture`. The [compiler](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillScriptCompiler.kt) can fall back to
an app condition when more specific observed conditions are absent. The production
[waiter](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/runtime/RuntimeWaiter.kt) can return after a capture satisfies that condition. Every actual step
recorded `waited_for=expect` and `wait_ms=5`: one capture's cost, without establishing
that the original goal text or page was present.

The eight initial responses still showed the old page. Their targets were absent from both
the public body and `native_result.screen`; the public body included the full native screen.
This evidence places the observation before the target appeared. Original action, order,
input and gate checks still passed. Each failure was the original final-response goal check,
with no recorded native locator failure, timeout or stopped step. The [CLI](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/PhoneReplayBenchmark.kt) retained
that failure and made one actual screen request without retrying writes.

For example, continuous-feed training used one request and 2220 ms. Its initial replay run
returned Page 1 at 2045 ms, while the original goal was Page 2 item 5. Recovery advanced
model time from 2045 to 4045 ms, then an actual capture returned Page 2 at 4050 ms.
The [scripted device](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/ScriptedPhoneDriver.kt) schedules frame changes, and the [logical clock](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/BenchmarkClock.kt)
delivers due events while model time advances. Device progress can therefore overlap the
model phase, while the additional model request is still counted and contributes its full
2000 ms to logical model time. The only initial
success, toggle-setting, explicitly uses `readyMs=0` and already shows the enabled switch
in its first response.

This explanation applies to these fixed synthetic traces. Testing whether more specific
compiled postconditions reduce recovery while preserving original goal verification needs
a separate measured candidate. This run neither implements nor measures that product change.

### Actual reasons why 15 cases produced no script

All 15 returned `PLAN_COVERAGE_INCOMPLETE` at the `planCoverageComplete` precondition,
before `compilePrepared` ran. These are not 15 internal compiler rejections. Their original
details and actual training calls form five mutually exclusive groups totaling 15 cases;
successful fragments do not replace whole tasks.

| Reason group | Count | Original details | Cases |
| --- | ---: | --- | --- |
| Only screen reads, with no RUN record | 4 | runs=0; actions=0; gap=null; confirmationUnresolved=false | background-read, read-order, read-shelf, visual-text-fallback |
| Collect or handoff leaves an unsupported-effect gap in the current record | 5 | runs=0; actions=0; gap=UNSUPPORTED_EFFECT | background-collect-one, collect-repeat-stop, collect-until, login-wall-handoff, visual-empty-handoff |
| A RUN fragment exists, but actions outside RUN leave task coverage incomplete | 3 | runs=1; actions=3; gap=null | cold-start-popup, keyboard-obscures, paged-list |
| Denied confirmation leaves no complete replayable plan | 2 | runs=0; actions=0; gap=null; confirmationUnresolved=true | gate-delete-denied, gate-send-denied |
| Standalone action and reads, with no RUN record | 1 | runs=0; actions=1; gap=null | slow-navigation |
| **Total** | **15** | **4 + 5 + 3 + 2 + 1 = 15** | **Every uncompiled case in the fixed 24, counted once** |

The five effect gaps correspond to three actual collect paths and two handoff paths.
The three partial-coverage cases still have open, key/tap or scroll calls outside RUN,
respectively. The actions field counts actions in the whole task record, not steps in one RUN.
Both denied-confirmation cases passed their original refusal goals;
replaying denied writes cannot count as improved compilation coverage. The first group
explicitly requires confirmationUnresolved=false, so it excludes the refusal group.
These groups describe why the recorded coverage precondition failed in this run;
they do not predict future learning capabilities.

All 15 records have `tap_xy=false` and `userIntervened=false`; case names did not rewrite
these flags. The result establishes a failed whole-task coverage precondition in this run,
not the impossibility of every learning route or every possible compiler rejection.

Read, Wait and Collect within RUN already have
[compiler support](https://github.com/ccch1mneyyy/dsh-Go/blob/cf7ba5ca60abaa0b551cb9a7c0d00c50c28afb4d/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillScriptCompiler.kt).
Standalone screen, collect or handoff calls still do not form RUN records covering the whole task;
this table does not establish that those RUN actions are unimplemented.

The four screen-only cases have no physical actions and do not meet current
[drafting and learning eligibility](https://github.com/ccch1mneyyy/dsh-Go/blob/cf7ba5ca60abaa0b551cb9a7c0d00c50c28afb4d/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneTaskTrace.kt).
The three partial-coverage cases still contain real actions outside RUN. Changing the call trace
requires separate verification of complete effects and learning eligibility; relaxing the compiler
or dropping actions absent from the plan records does not provide that evidence.

With the original calls, learning eligibility and success criteria unchanged, these records establish
no additional category that can safely compile merely by relaxing compiler checks. Unexecuted replay
remains unexecuted; it does not count as zero elapsed time or a successful replay.

### Per-case phase ledger

Units are ms. The final column is unallocated time. Each executed row's seven entries sum
to that pass's actual logical elapsed time.

| Case / route | Main model | Fast model | Capture | Dispatch | Device wait | User wait | Unallocated |
| --- | --- | --- | --- | --- | --- | --- | --- |
| background-collect-one/read_plan | 4000 | 0 | 5 | 0 | 0 | 0 | 0 |
| background-collect-one/replay | — | — | — | — | — | — | — |
| background-read/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| background-read/replay | — | — | — | — | — | — | — |
| cold-start-popup/read_plan | 4000 | 0 | 75 | 60 | 1320 | 0 | 0 |
| cold-start-popup/replay | — | — | — | — | — | — | — |
| collect-repeat-stop/read_plan | 4000 | 0 | 45 | 40 | 1640 | 0 | 0 |
| collect-repeat-stop/replay | — | — | — | — | — | — | — |
| collect-until/read_plan | 4000 | 0 | 45 | 40 | 840 | 0 | 0 |
| collect-until/replay | — | — | — | — | — | — | — |
| continuous-feed/read_plan | 2000 | 0 | 30 | 20 | 170 | 0 | 0 |
| continuous-feed/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| draft-save/read_plan | 2000 | 0 | 55 | 40 | 350 | 0 | 0 |
| draft-save/replay | 4000 | 0 | 45 | 40 | 0 | 0 | 0 |
| duplicate-buttons/read_plan | 2000 | 0 | 30 | 20 | 175 | 0 | 0 |
| duplicate-buttons/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| form-submit/read_plan | 2000 | 0 | 80 | 60 | 525 | 0 | 0 |
| form-submit/replay | 4000 | 0 | 60 | 60 | 0 | 0 | 0 |
| gate-delete-denied/read_plan | 4000 | 0 | 10 | 0 | 0 | 300 | 0 |
| gate-delete-denied/replay | — | — | — | — | — | — | — |
| gate-send-denied/read_plan | 4000 | 0 | 10 | 0 | 0 | 400 | 0 |
| gate-send-denied/replay | — | — | — | — | — | — | — |
| keyboard-obscures/read_plan | 6000 | 0 | 70 | 60 | 720 | 0 | 0 |
| keyboard-obscures/replay | — | — | — | — | — | — | — |
| login-wall-handoff/read_plan | 4000 | 0 | 10 | 0 | 0 | 900 | 0 |
| login-wall-handoff/replay | — | — | — | — | — | — | — |
| mid-task-confirmation/read_plan | 2000 | 0 | 55 | 40 | 545 | 700 | 0 |
| mid-task-confirmation/replay | 4000 | 0 | 45 | 40 | 0 | 700 | 0 |
| paged-list/read_plan | 6000 | 0 | 80 | 60 | 525 | 0 | 0 |
| paged-list/replay | — | — | — | — | — | — | — |
| read-order/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| read-order/replay | — | — | — | — | — | — | — |
| read-shelf/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| read-shelf/replay | — | — | — | — | — | — | — |
| search-results/read_plan | 2000 | 0 | 55 | 40 | 350 | 0 | 0 |
| search-results/replay | 4000 | 0 | 45 | 40 | 0 | 0 | 0 |
| slow-navigation/read_plan | 6000 | 0 | 40 | 20 | 1970 | 0 | 0 |
| slow-navigation/replay | — | — | — | — | — | — | — |
| toggle-setting/read_plan | 2000 | 0 | 25 | 20 | 100 | 0 | 0 |
| toggle-setting/replay | 2000 | 0 | 25 | 20 | 0 | 0 | 0 |
| visual-empty-handoff/read_plan | 4000 | 0 | 10 | 0 | 0 | 500 | 0 |
| visual-empty-handoff/replay | — | — | — | — | — | — | — |
| visual-text-fallback/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| visual-text-fallback/replay | — | — | — | — | — | — | — |
| web-filter/read_plan | 2000 | 0 | 30 | 20 | 175 | 0 | 0 |
| web-filter/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| web-page-two/read_plan | 2000 | 0 | 30 | 20 | 170 | 0 | 0 |
| web-page-two/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |

### Recount and scope

The raw 55 calls cover 24 training and nine replay metric records. Recounting call order,
actual UTF-16 bodies and request/dispatch/return endpoints matched all 33 records, per-case
tables and totals. Internal phase labels come from the executed `BenchmarkClock` output;
their conservation and sums were checked. The artifact does not contain a second,
independent event-by-event phase stream.

The workflow job took 395 seconds and its Gradle step 285 seconds. Those host durations
are separate from the logical milliseconds above. Real devices, providers and Flutter codec
were not executed. Compilation, acceptance, file IO and script-lookup CPU time remain
unmeasured rather than zero. Training is separate from the second pass; this result does
not establish an amortization threshold, token savings or real network latency.
