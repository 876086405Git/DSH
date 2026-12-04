# Discrete-event phone benchmark

[中文](benchmark.md) · [Evaluation workflow](README.en.md)

This document describes the current single-request benchmark. The four resources from before the launch-wait change remain available at [fixed commit b4870a01](https://github.com/ccch1mneyyy/dsh-Go/tree/b4870a01768e46016852cb8c54b162a70755e24e/app/android/app/src/test/resources/phone); current resources with the same names do not represent that historical run. See the [same-task request strategy comparison](plan-benchmark.en.md) for the separately named current-Core baselines, regression entry points and batched plans.

These JVM benchmarks feed deterministic device screens, accessibility events and scripted model requests through production `PhoneCore`. The 25 scenarios cover search, forms, toggles, paging, ads, slow navigation, continuous events, duplicate labels, keyboards, denied confirmations, handoffs, collection, background routing and text fallback boundaries. The default uses the baseline wait policy. See the [25-scenario wait comparison](wait-benchmark.en.md) for the production-waiter results. Neither establishes real-device speed or success rates.

## Running and reviewing the baseline

The existing Android JVM job runs `PhoneDeviceBenchmarkTest` and uploads a `phone-device-benchmark` artifact. To run just this suite:

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDeviceBenchmarkTest' \
  -x :app:compileFlutterBuildArm64Debug
```

Use the repository's normal Android JVM environment (JDK, Android SDK, Flutter plugins and Gradle). Reports are written to `app/build/reports/phone-benchmark/core-baseline.tsv` and `core-baseline-events.tsv` in the same directory, then compared byte-for-byte with `benchmark-core-baseline.tsv` and `benchmark-core-baseline-events.tsv` under `app/android/app/src/test/resources/phone/`. CI uploads both reports. Rows are sorted deterministically, without calendar timestamps or host performance measurements. Current reports are saved even when comparison fails.

The initial baseline runs production code from `04aab0ac3010f69118dc5e4fcdb83ea30426a253`. Before updating it, explain each counter change and verify that the scenario still checks its original goal. CI never accepts new totals automatically.

## Counter definitions

| Column | Scope |
|---|---|
| `model_calls` | Requests actually emitted by the scripted model, each producing one tool call; no final natural-language summary. No real provider runs, so this is not a runtime physical HTTP request counter |
| `screen_reads` | Simulated tree captures, including `target` verification, pre-action resolution, post-action capture and sparse-tree retries; not the number of screens returned to the model |
| `wait_ms` | Pure virtual device waiting advanced by `waitFor`, including post-action settling, sparse-tree retries and `awaitRuntime` after real `PhoneCore` system launch; capture time is separate |
| `output_chars` | Sum of actual `ToolOutput.text.length` values (UTF-16 code units), including the synthetic driver receipt; excludes tool schemas, replayed history and model output |
| `user_wait_ms` | Virtual time advanced when real policy calls the fake `UserGate`, separate from `wait_ms` |
| `elapsed_ms` | Virtual elapsed time including model, capture, dispatch, device waits and user waits; never host wall-clock time |
| `confirmations` | Confirmations actually requested by `SafetyGate` |
| `capture_nodes` | Sum of all nodes visited in each simulated capture, including roots, repeated captures and nodes that formatting may omit; not actual Android `TreeCapture` visits or timing |
| `dispatches` | Device transitions actually consumed, including launch and internal `collect` scrolls; policy refusals do not dispatch |
| `handoffs` | Calls from production `PhoneCore` to the fake handoff gate; no evidence that device takeover UI appeared |
| `ocr_calls` | Calls to pure `LocalOcrBoundary` / `LocalOcrVisual` using synthetic recognized results; no recognizer executes |
| `events` | Synthetic accessibility events actually delivered before the scenario ends; pending future events are excluded |
| `wait_events` | Those events delivered during device `waitFor` intervals; excludes events during capture, dispatch, model or user time |
| `noise_events` | Those events explicitly labeled unrelated noise by the fixture; not a runtime causal classifier |

The summary magic is `# phone-device-benchmark-v2`, preserving the original eight columns and appending seven. The event table magic is `# phone-device-benchmark-events-v1`, with columns `scenario`, `bucket_start_ms`, `event_type`, `events`, `wait_events`, `noise_events`. Each bucket spans 1000 virtual milliseconds from the scenario start; sorting is by scenario, bucket and type. Types are `content_changed`, `window_changed` and `text_changed`. Only nonzero delivered buckets are emitted, without a scenario coverage manifest. Missing event rows cannot be inferred as zero when comparing that table alone. The summary includes the complete scenario set, including scenarios with no events.

The model receives only returned tool text and uses its public screen and element IDs. Delta screens retain unchanged IDs according to the existing protocol. Duplicate labels require an explicit occurrence. Each device transition checks the actual operation, target `viewId`, typed value and submit flag. Selecting the wrong target fails the benchmark instead of rewarding fewer actions.

## Fixed inputs and coverage

All delays are **synthetic fixture inputs**: model generation normally advances 200 ms, capture 5 ms and dispatch 20 ms. The final slow-navigation request advances 500 ms; each script explicitly supplies confirmation and handoff delays. These values are not device measurements. Pure Kotlin computation and injected recognized results add no separate virtual duration. Each scenario checks `elapsed_ms = scripted model time + scripted dispatch time + screen_reads × 5 + wait_ms + user_wait_ms`; this only constrains simulated time partitioning.

Tree changes and events are independent: a new tree can arrive silently, and events can continue after content is ready. `web-page-two` has one content-transition fixture event plus three explicitly unrelated content changes from other UI. Those changes still extend the baseline all-event quiet wait. The baseline service subscribes to content, window and text changes; `PhoneA11yService.onAccessibilityEvent` advances its global `EventClock` for delivered events. This fixture does not inject notification-state types absent from its XML subscription. The test checks a 500 virtual millisecond difference between these two fixed inputs under the same rule; this input comparison is not an optimization gain.

| Scenario | Deliberate condition |
|---|---|
| `search-results` | Focus a search field, show the keyboard, type/submit and read results |
| `form-submit` | Fill two distinct fields, then tap submit separately |
| `toggle-setting` | Update an in-app switch without any accessibility event |
| `paged-list` | Scroll three pages and check the final item on each page |
| `cold-start-popup` | Use system launch; an ad appears at 900 ms, then dismiss and navigate |
| `slow-navigation` | The first event leaves a sparse loading page; content arrives at 2300 ms and requires another read |
| `continuous-feed` | Events every 100 ms for 4000 ms, reaching the wait cap |
| `duplicate-buttons` | Two visible buttons with the same label; select the second explicitly |
| `keyboard-obscures` | Input hides a target; press Back before tapping it |
| `mid-task-confirmation` | An ordinary action followed by a sensitive send action; the second confirmation waits 700 ms |
| `read-shelf` / `read-order` | Read shelf P=17 and amber/stone/white in display order; both dispatch nothing |
| `draft-save` | Enter synthetic draft LAB-青岚, save, and read fixture state showing one save and zero sends |
| `login-wall-handoff` | Hand off a login wall; real core observes the screen again after the user resumes |
| `login-code-refused-handoff` | Real policy hard-refuses a code-field tap, then hands off; no input or dispatch |
| `gate-send-denied` / `gate-delete-denied` | Real confirmation policy requests consent; fake user denial produces zero dispatches |
| `web-page-two` / `web-filter` | Read W4=42g on page two and two ordered filtered circles; the former includes unrelated content-change noise |
| `collect-until` | One tool request scrolls twice, reads three pages and stops at target text with 15 deduplicated items |
| `collect-repeat-stop` | Stop after two pages add no items; retain the baseline extra 800 ms on-demand loading wait |
| `background-read` / `background-collect-one` | Route `b` screen IDs; single-page collection uses the published list cache without another capture |
| `visual-empty-handoff` | Sparse tree and synthetic no-frame result request handoff, then observe again after user action |
| `visual-text-fallback` | Synthetic text passes through real OCR boundary/formatting functions; V numbers do not become native element IDs selectable by the model |

The added reading, draft, login, confirmation and web flows derive from tune-case goals in `cases.json`. Collection, background routing and text boundaries are additional mechanism fixtures. No holdout result is used to claim generalization, and none of these simulated runs provides on-device acceptance evidence for [the case catalog](cases.json). Save counts, page state, takeover UI and answers still require independent device verification.

Production `PhoneCore`, `PhoneTasks`, `SerialWorker`, `SafetyGate`, `ScreenFormat`, `ScreenDigest`, `CollectedItems`, observation comparison and pure OCR boundary/formatting code execute unchanged. `ScriptedPhoneDriver` replaces Android device interfaces and models the baseline main-screen capture pattern: target verification, action revalidation, post-action read and up to four sparse-tree retries spaced 400 ms apart. Action receipts explicitly say `Fixture … accepted.`; character totals are suitable for comparisons using the same fixture, not claims about a real app's response length.

Main-screen `collect` executes production `ScreenFormat.followList` and `CollectedItems.readPage`. Its adapter copies the complete-list loop in `MainScreenDriver.collect`, stopping after two pages add nothing, with a 1200 ms first-event deadline, 350 ms quiet interval, 3000 ms cap per scroll and an extra 800 ms pause after no additions. It does not exercise native node liveness, truncated captures, actuator rejection or cancellation races. The background fixture only copies `BackgroundDisplay.collect(max_pages=1)` cache semantics, using the main-screen pure formatter for its synthetic list. Actual `BackgroundTree` serialization, background scrolling and virtual-display lifecycle do not run; a `b` prefix does not establish background isolation.

Text fallback supplies synthetic `LocalOcrResult` values and a declared admitted viewport to production pure functions. It does not execute `MainScreenDriver.ocrAllowed`, screenshot capture, ML Kit, permission/privacy admission or freshness validation, and does not mint executable visual-target evidence. Successful text, no-frame messages and V-number parsing only establish this boundary, not real OCR availability or reliability.

Baseline `EventClock` binds directly to Android `SystemClock`, `Looper` and `Object.wait`. Ordinary actions use its simulated 1500 ms first-event deadline, 300 ms quiet interval and 3000 ms total cap. At a deadline tie the simulator delivers events before checking the deadline; Android scheduling does not guarantee this ordering. The suite does not execute Android `EventClock`, Binder, native input readback, a recognition engine, screenshots, actual background screens or platform scheduling, and cannot establish real-device speed or error rates.

The driver's wait policy is replaceable. The [runtime comparison](wait-benchmark.en.md) connects production `RuntimeWaiter` to the same clock while preserving scenario events and postconditions. The [request strategy comparison](plan-benchmark.en.md) invokes production `run` with actual batched requests; counts come from requests emitted by the fake model. It does not measure physical provider requests or a fast model's behavior.
