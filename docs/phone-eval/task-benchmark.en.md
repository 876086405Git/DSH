# The same 25 tasks: individual calls, conservative run, and task-first

[中文](task-benchmark.md) · [Build and reproduce](../../tooling/phone_task_benchmark/README.en.md) · [Original two routes](plan-benchmark.en.md) · [Raw scenario table](task-benchmark.tsv)

This run uses actual main `7dfb3a2d485705118cdbc0d08d26016d77d1ab3c` after the
fast lane merged. Its phone production sources are byte-identical to merge commit
`2301d3a6848e6acd1d53065195f27724dca65391`. All three routes execute the same 25
scenarios again; no old integration measurements are relabeled. The shared fixture
honors full-screen results and the real RuntimeWait condition callbacks. The run
column retains conservative grouping, separately from the read-batching policy.
The `db306b2` integration observations in version `150cb7a` remain historical data.

All 25 scenarios actually attempt task. Twenty-four satisfy the original action,
consent/refusal, human-flow, and final assertions. The verification-code scenario
hits an earlier SENSITIVE refusal and is not equivalent to its original refusal
wording and subsequent human flow. All executed totals and the same strictly
verified 24-scenario subset are therefore reported separately.

Membership in the verified subset requires the original checkpoints in order,
with the original actions, consent policy, and human flow. Slow navigation adds
counted successful read-only observations between those checkpoints. This preserves
checkpoint semantics; it does not require each original timed request to receive
the same response at the same instant. Extra requests, text, and time all count.

## Actual totals

| Set / route | Cases | Main requests | Fast requests | Main text UTF-16 | Fast observations UTF-16 | Logical ms |
|---|---:|---:|---:|---:|---:|---:|
| All / individual | 25 | 58 | 0 | 10513 | 0 | 26355 |
| All / conservative run | 25 | 52 | 0 | 9383 | 0 | 25180 |
| All / task-first, including fallback and limitation | 25 | 36 | 47 | 7064 | 11990 | 28690 |
| Verified / individual | 24 | 55 | 0 | 10068 | 0 | 25040 |
| Verified / conservative run | 24 | 49 | 0 | 8938 | 0 | 23865 |
| Verified / task-first, including fallback | 24 | 35 | 46 | 6538 | 11801 | 28280 |

Fewer main requests come with actual additional fast requests and observations.
For these fixed model delays and device events, the verified set takes more logical
time. The lower main-request count does not establish an overall speedup.

Main requests are counted when the scripted controller enters MCP, **not at physical
main-provider POSTs**. Fast requests are counted at production HTTP client `send`.
Both production bridges, task admission, Sessions, Core, the interpreter, and consent
policy execute. Device and provider behavior are fixtures. JSON-line peers replace
platform transport; Flutter codecs, Android sockets, the outer real engine, real
providers, and physical devices are not executed.

Main text is the full received `ToolOutput.text`, including the final task goal and
step summary. Fast observations are the `screens` and `collected_data` bodies in
actual POSTs. Repeated screens count again; request system/goal/hint/steps and JSON
are not added. Internal native child bodies are auxiliary TSV data; bodies never
sent to the model are not fast observations. Both columns count UTF-16 units, not
tokens, full prompts, HTTP framing, or images. Missing usage does not become tokens.

## Time decomposition for the same verified 24 cases

Every existing clock `advance` records exactly one category. Values come from the
executed ledger, not request counts multiplied by one delay. Ordinary requests use
a declared 200 ms; slow navigation retains its original 500 ms thinking delay.
Captures and dispatches keep their declared fixture costs. These are not measured
provider or device speeds.

| Actual category | Individual ms | run ms | task-first ms | task − individual | task − run |
|---|---:|---:|---:|---:|---:|
| Main thinking | 11300 | 10100 | 8200 | -3100 | -1900 |
| Fast thinking | 0 | 0 | 9500 | +9500 | +9500 |
| Device captures | 805 | 830 | 910 | +105 | +80 |
| Action dispatch | 560 | 560 | 560 | 0 | 0 |
| Device waiting | 9575 | 9575 | 6310 | -3265 | -3265 |
| Consent and human waiting | 2800 | 2800 | 2800 | 0 | 0 |
| Unallocated | 0 | 0 | 0 | 0 | 0 |
| Total | 25040 | 23865 | 28280 | +3240 | +4415 |

The differences reconcile exactly for this executed trajectory:

- task − individual: `+6400 (main + fast thinking) +105 (capture) −3265 (device wait) = +3240 ms`.
- task − run: `+7600 (main + fast thinking) +80 (capture) −3265 (device wait) = +4415 ms`.

Dispatch and human time are unchanged; unallocated time is zero. Less waiting is
not evidence of a waiter optimization. The asynchronous device continues progressing
during model thinking, so the same event may already have happened when the next
tool request arrives. Changing model delays may change observations, repeated-screen
guards, and recovery routes, and requires another execution. These fixed-trajectory
equalities do not establish real latency thresholds or global strategy optimality.

Event callbacks apply original frame changes without advancing the clock again.
Tags preserve event order and waitMs. The seven categories reconcile to each case's
actual clock. If model delay overlaps native prelaunch, complete elapsed is unknown,
not zero. No row in this run has that unknown. Production Dart Timer/Stopwatch remains
real-time; separately saved receipt duration includes consumer backpressure and is
not pure model inference time.

## Limitations and mixed recovery

- `login-code-refused-handoff`: the real plan's first read sees the verification-code
  field, returns SENSITIVE, and dispatches zero taps. The original assertion requires
  a different refusal body followed by native human handoff. Only 1/3 response checks
  complete and the human segment is not reached. The failure is retained without
  repeating a sensitive tap to obtain the old wording. Its 410 ms is an executed
  prefix, excluded from equivalent-work benefit comparisons.
- `slow-navigation`: the original tap→Loading assertion first passes. Successful pure
  reads of a complete current Loading screen are auxiliary only and do not satisfy
  the final Search-results assertion. After production repeated-screen protection
  returns control, at most four main recovery reads retain each original 500 ms
  delay. Actual counts are main 5 / fast 3 and 3175 ms, with ledger
  `2200 + 900 + 55 + 20`; the original 3/3 assertions pass. This is mixed recovery.
  A separate always-Loading world uses the same build, budgets, and final assertion.
  It also produces 5 / 3 requests and 3175 ms, but only 2/3 checks and
  `goal_verified=false`. Later success never erases an existing error or timeout.
- `collect-until`: this fixed plan protocol has no until, so task explicitly returns
  control and the original collect retains its until text and five-page cap. Human
  cases execute actual native handoff; subsequent task hints carry its actual
  non-error reply. Background cases establish observation through the public screen
  tool. All main preludes and fallbacks count; operator return is not human completion.

## Per scenario

“Task main / fast” separates actual request types. Text columns use the definitions
above; auxiliary native text is in the TSV. A “no” row retains executed measurements
but is excluded from the verified set.

| Scenario | Verified | Individual main | run main | Task main / fast | Individual text | run text | Task main / fast text | Individual ms | run ms | Task ms |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| background-collect-one | yes | 2 | 2 | 2 / 2 | 309 | 309 | 399 / 695 | 405 | 405 | 820 |
| background-read | yes | 1 | 1 | 2 / 1 | 196 | 196 | 258 / 196 | 205 | 205 | 610 |
| cold-start-popup | yes | 3 | 2 | 1 / 4 | 599 | 380 | 122 / 1251 | 2050 | 1855 | 2465 |
| collect-repeat-stop | yes | 2 | 2 | 1 / 2 | 482 | 482 | 270 / 659 | 2125 | 2125 | 2330 |
| collect-until | yes | 2 | 2 | 2 / 1 | 662 | 662 | 1001 / 179 | 1325 | 1325 | 1525 |
| continuous-feed | yes | 2 | 2 | 1 / 2 | 385 | 385 | 83 / 537 | 620 | 620 | 725 |
| draft-save | yes | 3 | 2 | 1 / 2 | 594 | 362 | 142 / 533 | 1045 | 850 | 845 |
| duplicate-buttons | yes | 2 | 2 | 1 / 2 | 377 | 377 | 108 / 518 | 625 | 625 | 830 |
| form-submit | yes | 4 | 2 | 1 / 2 | 706 | 359 | 120 / 534 | 1465 | 1070 | 965 |
| gate-delete-denied | yes | 2 | 2 | 1 / 1 | 191 | 191 | 410 / 162 | 710 | 710 | 715 |
| gate-send-denied | yes | 2 | 2 | 1 / 1 | 200 | 200 | 439 / 171 | 810 | 810 | 815 |
| keyboard-obscures | yes | 4 | 4 | 1 / 2 | 744 | 744 | 108 / 541 | 1650 | 1650 | 1250 |
| login-code-refused-handoff | no | 3 | 3 | 1 / 1 | 445 | 445 | 526 / 189 | 1315 | 1315 | 410 |
| login-wall-handoff | yes | 2 | 2 | 3 / 2 | 407 | 407 | 670 / 375 | 1310 | 1310 | 1915 |
| mid-task-confirmation | yes | 3 | 2 | 1 / 2 | 457 | 360 | 112 / 518 | 1940 | 1745 | 1845 |
| paged-list | yes | 4 | 4 | 1 / 4 | 797 | 797 | 129 / 1253 | 1465 | 1465 | 1365 |
| read-order | yes | 1 | 1 | 1 / 1 | 149 | 149 | 90 / 149 | 205 | 205 | 405 |
| read-shelf | yes | 1 | 1 | 1 / 1 | 182 | 182 | 55 / 182 | 205 | 205 | 405 |
| search-results | yes | 3 | 2 | 1 / 2 | 596 | 361 | 93 / 535 | 1045 | 850 | 950 |
| slow-navigation | yes | 3 | 3 | 5 / 3 | 485 | 485 | 805 / 677 | 2930 | 2930 | 3175 |
| toggle-setting | yes | 2 | 2 | 1 / 2 | 306 | 306 | 88 / 579 | 545 | 545 | 750 |
| visual-empty-handoff | yes | 2 | 2 | 3 / 2 | 341 | 341 | 657 / 310 | 910 | 910 | 1515 |
| visual-text-fallback | yes | 1 | 1 | 1 / 1 | 281 | 281 | 172 / 280 | 205 | 205 | 405 |
| web-filter | yes | 2 | 2 | 1 / 2 | 327 | 327 | 126 / 446 | 625 | 625 | 830 |
| web-page-two | yes | 2 | 2 | 1 / 2 | 295 | 295 | 81 / 521 | 620 | 620 | 825 |

## Reproducibility and provenance

The native runtime was first built from 56 inputs, including 48 actual-main
production files. Only fixture and test classes were subsequently recompiled and
replaced; existing production classes stayed byte-identical. The new Dart kernel
uses the same actual-main sources. All three routes, their ledgers, and the persistent
Loading control were executed again with the same final driver.

The first attempt exposed a synthetic background-header mismatch: it had followed
the main screen's compact separators, so the production parser rejected the initial
background observation. The correction changes only the background header to the
spaced separators and background marker emitted by `BackgroundTree`. Nodes, body,
IDs, original assertions, and clock behavior remain unchanged. Public snapshots and
private runtime frames share this formatting outlet. This is not the complete real
background reader; the tree remains a fixture. The two baseline background bodies
each gain 14 UTF-16 units, with unchanged time and request counts. The failed first
attempt remains evidence of the fixture mismatch, not a product background failure.

The separate read-batching policy exposes a slow-navigation intermediate-observation
issue once complete wait conditions execute. Its correction is separate from this
table's conservative run column. The 31 pure-context and 3 transport checks cover
only their own boundaries. See the [harness instructions](../../tooling/phone_task_benchmark/README.en.md)
for reproduction commands, manifests, and the reporter.
