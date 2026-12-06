# Model-delay route comparisons

[中文](model-delay.md) · [Task benchmark](task-benchmark.en.md)

The experiment fixes the original 24 common-goal scenarios and executes individual
calls, conservative run plans, and a task-first route. The existing
login-code-refused-handoff case remains only in the 25-case legacy control.
The comparison cohort never changes with the parameters. New failures, unknowns,
and unfinished cases remain in their parameter point.

`--include-read-plans` actually adds a `read_plan` baseline; omitting it retains the original three routes.
`PhoneDelayBenchmark run` uses `ACTIONS_ONLY`, while the same producer's `read_plan` route uses
`READS_AND_ACTIONS`, the existing [read-plan grouping strategy](plan-roundtrips.en.md). These are distinct
profiles. Historical 25-case read-plan counts cannot replace the 24-case conservative baseline or
predict its new timings. The new route retains the order of delay mapping, grouping, and execution,
including the original transient-response boundaries, intermediate checks, gates, and final goals.

## Inputs and timing scope

| Group | Each main request M | Each fast request F |
|---|---:|---:|
| A | 200 ms | 200 ms |
| B | 2,000 ms | 500 ms |
| C | 5,000 ms | 800 ms |
| D | 8,000 ms | 1,200 ms |

These are uniform overrides. Each scripted model request in every baseline route uses M.
Every task-route MCP request, including background pre-reads, handoff, a resumed task,
and recovery reads, also uses M. Every actual localhost HTTP request uses F. This also replaces the old slow-navigation 500 ms main-read rule
and the 500 ms second-fast-request rule. A fresh legacy control retains those rules.
A and legacy are different inputs; old results cannot simply be relabelled A.

Only model-delay inputs change. Devices, actions, confirmations, human waits, stopping
conditions, original goals, and response assertions remain unchanged. The asynchronous
device can advance during model thinking. Reads, waits, results, and routes may therefore
change; they must be executed rather than inferred from old counts and new delays.

Each case records six mutually exclusive elapsed components: main thinking, fast thinking,
capture, dispatch, device waiting, and confirmation/human waiting. Unallocated advancement
is a separate seventh column. The actual logical-clock ledger must reconcile with elapsed
time. An incompletely timed overlap between model advancement and native execution keeps
elapsed unknown. Production Dart Timer/Stopwatch behavior remains intact and is distinct
from this fixture ledger. Real devices, real providers, and the Flutter codec are not run.

## Which deadlines advance with the parameters

Logical advancement changes BenchmarkClock. The fixture connects PhoneEnv.nowMs,
PhoneTasks, SerialWorker, PhoneTaskSessions, and native PhoneOperatorBridge to that clock.
RuntimeWaiter observation waits, interpreter remaining time, and native admission deadlines
therefore read its advanced value.

In the task route, M advances after MCP parsing but before the current Sessions/Bridge admission. That call's
640,000 ms total deadline starts at the subsequent admission. F advances inside an already
started task, affecting native remaining-time checks, child admission, and the final
PhoneCallWork.run reply-commit check. Parameter changes can also change which device events
have occurred and whether original observations or goals hold; they are not merely additive.

The following still use wall time:

| Component | Behavior retained in this experiment |
|---|---|
| Dart Bridge | requestLog.now uses Stopwatch; its entry Timer and configuration-time remaining budget use wall time |
| Dart operator loop | Bridge supplies no virtual now, so the default Stopwatch and real Timer remain |
| HTTP/SSE | Response-header Future.timeout is 30 seconds; default SSE idle timeout is 45 seconds |
| JVM coordination | SerialWorker reads logical budget values, but its 50 ms Future.get polling and monitor waits remain real thread waits |
| Outer transport | The peer directly calls PhoneCallWork.run; Android host schedule-based deadline delivery and the real engine socket are not run |

After receiving HTTP, the fixture immediately asks the native peer to advance logical F;
it does not actually sleep for F milliseconds. A large F is therefore not an equivalent
simulation of provider response latency, network timeout, or the complete end-to-end task
deadline. Measured boundaries apply only to this device-event, model-input, and mixed-clock
contract. Real process/thread failures remain execution errors. The four-read slow-navigation
recovery limit is unchanged; uniform A never silently restores the old 500 ms exceptions.

## Execute

The ordinary PR Android JVM job keeps its original Gradle command. It does not load this experiment's
init script, generate runtime metadata, or run the delay matrix. The separate
[Phone delay benchmark workflow](../../.github/workflows/phone-delay-benchmark.yml) runs the 57-point
experiment through manual `workflow_dispatch` with `measurement=delay-matrix`; full Git history and runtime export belong there.
The default `measurement=replay` runs the separate [skill-replay B comparison](skill-replay.en.md), without repeating these 57 points.
A manual run identifies the selected ref's actual checkout and marks PR scope not applicable when there is no PR base.

Alternatively, run the following commands from the repository root with the actual Gradle Test runtime classpath.
The init script exports the configured :app:testArm64DebugUnitTest classpath, test-class
directories, Java launcher, and Git identity. It does not guess build directories or mix
older standalone production classes into the run.
The required-point example below enables read-plan and actually executes four routes.

~~~sh
PHONE_MATRIX_BUILD="$PWD/../phone-delay-build"
PHONE_MATRIX_OUT="$PWD/../phone-delay-results"
(cd app/android && gradle --stacktrace \
  -I ../../tooling/phone_task_benchmark/ci-runtime.init.gradle \
  -PphoneBenchmarkRuntimeFile="$PHONE_MATRIX_BUILD/gradle-runtime.json" \
  :app:testArm64DebugUnitTest -x :app:compileFlutterBuildArm64Debug)
python3 tooling/phone_task_benchmark/build.py --part dart \
  --packages app/.dart_tool/package_config.json --out "$PHONE_MATRIX_BUILD"
python3 tooling/phone_task_benchmark/delay_sensitivity.py \
  --build "$PHONE_MATRIX_BUILD" --native-classpath "$PHONE_MATRIX_BUILD/gradle-runtime.json" \
  --out "$PHONE_MATRIX_OUT" --suite mandatory --include-read-plans
~~~

Use a new result directory each time. The mandatory suite actually executes the 25-case
legacy control for the selected routes, four 24-case parameter groups, and the persistent-Loading
negative control. Each baseline route with the same M is executed once within a batch. The negative control must actually attempt task while the original final
Search-results assertion remains false. Failures and unknowns still emit every case;
each comparison has its own eligibility rule below.

The separate manual workflow preserves its Android JVM check's exit status. If runtime metadata was
produced, measurement can still record results after a JUnit failure; this does not turn
that failed check green. Artifacts retain raw requests, responses, counts, assertions,
parameters, ledgers, commands, and source identity. Compact parameter results and the
per-case fast-request ranking also appear in job logs. Unexecuted points have no results.

## Outputs and eligibility

results.json contains each fixed 24-case cohort, descriptive totals, and comparison
eligibility. cases.tsv retains every route/case, failure, null, count, and ledger component.
fast-requests.tsv sorts all 24 cases within each group by descending fast requests, with
unknowns last. summary.md contains totals and timing components.

The original task-minus-single and task-minus-run comparisons still require all three original
routes to pass all 24 goals with known elapsed values and complete ledgers. An optional
read-plan failure does not change that original eligibility rule.

| Field | Required routes |
|---|---|
| eligible_for_comparison | Original single, run, and task routes |
| eligible_for_read_plan_comparison | task and read_plan |
| all_four_routes_complete | Complete goals and timing for all four routes |
| delta_read_plan_ms | Actual task-minus-read_plan only when that pair is eligible; otherwise null |

Original three-route eligibility does not imply four-route completeness, and an eligible new
pair does not imply that the original three routes passed. All read-plan counts, six-phase
ledgers, failures, and unknowns remain in raw outputs and a separate summary table. Its
boundaries connect only its own adjacent valid measured points, never across a failed or
unknown point. Counts from unfinished work describe a prefix, not completed performance.
Unknown never becomes zero. Main counts use the original ScriptedPhoneModel request boundary
in every baseline and MCP ingress in the task route; none is a physical main-provider POST.
Fast counts remain production HTTP client.send.
Character columns retain main ToolOutput UTF-16 and actually delivered fast observations,
not full prompts, JSON wrappers, or tokens.

## Find measured break-even intervals

Run the four required points first. A later coarse grid fixes M at 200, 2000, 5000, and
8000 and actually tests F/M at 0, 0.1, 0.25, 0.5, 0.75, 1, 1.5, and 2, adding the required
C and D values for 34 distinct points. This command prints the plan without measuring:

~~~sh
python3 tooling/phone_task_benchmark/delay_sensitivity.py --suite coarse --plan-only
~~~

After checking mandatory results, execute --suite coarse into another fresh directory.
For each fixed M, the report lists only adjacent valid measured points whose signs differ,
plus actual zero-difference points. Invalid points are not bridged. Multiple sign-change
intervals remain separate. Unmeasured regions stay unknown; elapsed time, request counts,
and completion are not assumed globally monotonic in the fast delay.

Refinement requires another actual run with --suite points --point MAIN_MS:FAST_MS.
For example, --point 200:150 is merely a new input, not evidence that 150 is near a boundary.
State measured endpoints and resolution; do not extrapolate real-phone thresholds from
one fixed trajectory.

## 63-point refinement of the measured coarse grid

The [first coarse-grid CI job](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46843840007/job/143332909802) actually ran 34 parameter points and the legacy control. Its checkout was `91c58c77abd534f93cf78f81ee33a19f809b2036`, merging main `59fe5353` with `aaf9e423`, with tree `16fa9cb7d4efdb78c7632ed20eb64eaa4a6118cf`. This batch uses the existing `--suite points` entry point to divide each of six measured sign-change intervals into ten equal parts:

| Fixed M (ms) | Measured coarse F interval against run (ms) | Measured coarse F interval against individual calls (ms) | This batch's F step (ms) | Unique points |
|---:|---:|---:|---:|---:|
| 2000 | 500–1000 | 1000–1500 | 50 | 21 |
| 5000 | 1250–2500 | 2500–3750 | 125 | 21 |
| 8000 | 2000–4000 | 4000–6000 | 200 | 21 |

Each shared interval endpoint runs once, giving 63 points: nine previously measured endpoints rerun in this batch and 54 new inputs. The F/M sampling interval is 2.5 percentage points in all three groups. All eight M=200 coarse points were ineligible because original goals failed. Their failure records remain intact; this batch does not refine them.

Every point still executes the fixed 24 cases. The two baselines for each M are cached only within this batch; legacy and the persistent-Loading negative control run again. The original four-recovery limit, failure and unknown semantics, model scripts, and goal assertions remain unchanged. Results report adjacent valid measured sign-change intervals and observed ties, not continuous roots or a globally unique boundary.

The existing 25-minute job limit remains. Coarse-grid wall time informs scheduling only, not performance results for the refinement points. Before comparison, verify that the new CI's actual production sources, fixtures, oracle, and helpers match the coarse checkout above; report any changed version separately.

The [63-point refinement CI job](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46849606691/job/143351369666) has now executed that batch. Its checkout was `9e6c0ae0049ae27d579a10585635fcc12ddb6ced`, merging main `59fe5353` with `368a79a6`, with tree `9a7e7529f93695da55483b409833d9bf34b551fb`. All three routes completed the fixed 24 goals at all 63 points; the persistent-Loading negative control still failed its goal. No exact zero difference was observed.

## Additional runs around integer-millisecond candidates

The preceding batch measured these adjacent sign-change intervals. Deltas are task minus the named baseline, in milliseconds:

| Fixed M | F interval against run | Actual endpoint deltas | F interval against individual calls | Actual endpoint deltas |
|---:|---:|---:|---:|---:|
| 2000 | 800–850 | −400 / +1900 | 1050–1100 | −875 / +1425 |
| 5000 | 1875–2000 | −5080 / +795 | 2625–2750 | −2435 / +3315 |
| 8000 | 3200–3400 | −10 / +9190 | 4200–4400 | −1985 / +7215 |

The additional candidates retain these 23 distinct inputs, which will run together with the coarse grid:

| Fixed M (ms) | F inputs in this batch (ms) |
|---:|---|
| 2000 | 800, 808, 809, 850, 1050, 1069, 1070, 1100 |
| 5000 | 1875, 1983, 1984, 2000, 2625, 2677, 2678, 2750 |
| 8000 | 3200, 3201, 3400, 4200, 4243, 4244, 4400 |

Twelve measured fine-grid endpoints rerun within the same batch, alongside eleven new inputs. The new positions come from arithmetic estimates of observed local changes; these estimates are only a hypothetical basis for selecting points, not measured results or proof that Δ=0. In particular, M=8000 and F=3200 led run by only 10 ms, so the adjacent integer needs an actual execution. If a new point fails, remains unknown, or does not bracket a sign change, retain the wider measured interval. Do not interpolate missing values or claim a continuous root or a globally unique boundary.

The fixed 24 goals, four-recovery limit, and 25-minute job limit are unchanged. The original
M=200 failures remain recorded. Before comparison, verify the new checkout's production sources,
fixtures, oracle, and helpers and check the rerun endpoints; the preceding batch's source
identity cannot be assumed.

## One 57-point batch with optional read-plan

This batch generates 34 points from the existing `points_for("coarse")` rule and unions
them with the 23 inputs above, actually executing 57 distinct points including A–D. Historical
measurements are not inserted into the new table. The separate manual workflow retains the
`--suite points --include-read-plans` entry point for reruns.
Task actually runs at every point; single, run, and read_plan each cache their own route/M
baseline only within the batch. Legacy and persistent Loading run again. New read-plan goal
counts, request counts, and timings come from this actual batch; they are not extrapolated from the
historical 41 or 38 requests.

This batch integrates newer mainline production sources. Every selected route must use the
same actual checkout. The coarse and 63-point batches above retain their own fixed sources
and are not presented as executions of this batch. Read-plan may fail: four-route completeness
and each comparison's eligibility are separate outputs. The original three routes retain
their original comparison rule; no cases or assertions are removed to enable the new comparison.

The 57-point batch and read-plan completed in [CI run 46859846583](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46859846583/job/143386011407),
with source `c7005a8bf128e7f3baac80f288a79148dc85b30f` and actual checkout `aa1152a97b68b2eeff93cf3da0185fa3e182c521`.
For the fixed 24 cases, B/C/D read-plan totals were 89,745/203,745/317,745 ms, versus task totals
of 97,565/207,365/314,960 ms. A was ineligible on all four routes because slow-navigation did not finish.
The run's logs and artifact retain the complete per-case tables, six-phase ledger, adjacent measured
sign-change intervals, and failures.

Those results belong to that fixed source, not a later mainline or the new workflow. When the matrix
wiring moved to the separate manual workflow, that new manual matrix had not run (NOT_RUN).
The later [replay B profile](skill-replay.en.md) is recorded separately and cannot establish a fresh
execution of these 57 points. Ordinary PR CI does not automatically repeat the matrix experiment.
