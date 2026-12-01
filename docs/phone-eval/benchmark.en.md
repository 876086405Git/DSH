# Discrete-event phone benchmark

[中文](benchmark.md) · [Evaluation workflow](README.en.md)

These JVM benchmarks feed deterministic device screens, accessibility events and scripted model requests through production `PhoneCore`. Ten scenarios cover search, forms, toggles, paging, launch ads, slow navigation, continuous events, duplicate labels, keyboard occlusion and confirmation during a task.

## Running and reviewing the baseline

The existing Android JVM job runs `PhoneDeviceBenchmarkTest` and uploads a `phone-device-benchmark` artifact. To run just this suite:

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDeviceBenchmarkTest' \
  -x :app:compileFlutterBuildArm64Debug
```

Use the repository's normal Android JVM environment (JDK, Android SDK, Flutter plugins and Gradle). The report is written to `app/build/reports/phone-benchmark/current.tsv` and compared byte-for-byte with `app/android/app/src/test/resources/phone/benchmark-baseline.tsv`. Rows are sorted by scenario ID, without timestamps or host performance measurements. The current report is saved even when the comparison fails.

The initial baseline runs production code from `04aab0ac3010f69118dc5e4fcdb83ea30426a253`. Before updating it, explain each counter change and verify that the scenario still checks its original goal. CI never accepts new totals automatically.

## Counter definitions

| Column | Scope |
|---|---|
| `model_calls` | Requests actually emitted by the scripted model, each producing one tool call; no final natural-language summary |
| `screen_reads` | Simulated tree captures, including `target` verification, pre-action resolution, post-action capture and sparse-tree retries; not the number of screens returned to the model |
| `wait_ms` | Virtual device waiting, including post-action settling, sparse-tree retries and the real `PhoneCore` launch `env.sleep` |
| `output_chars` | Sum of actual `ToolOutput.text.length` values (UTF-16 code units), including the synthetic driver receipt; excludes tool schemas, replayed history and model output |
| `user_wait_ms` | Virtual time advanced when real policy calls the fake `UserGate`, separate from `wait_ms` |
| `elapsed_ms` | Virtual elapsed time including model, capture, dispatch, device waits and user waits; never host wall-clock time |
| `confirmations` | Confirmations actually requested by `SafetyGate` |

The model receives only returned tool text and uses its public screen and element IDs. Delta screens retain unchanged IDs according to the existing protocol. Duplicate labels require an explicit occurrence. Each device transition checks the actual operation, target `viewId`, typed value and submit flag. Selecting the wrong target fails the benchmark instead of rewarding fewer actions.

## Fixed inputs and coverage

All delays are **synthetic fixture inputs**: model generation normally advances 200 ms, capture 5 ms and dispatch 20 ms. The final slow-navigation request advances 500 ms and the mid-task confirmation 700 ms. These values are not device measurements. Tree changes and events are independent: a new tree can arrive silently, and events can continue after content is ready.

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

Production `PhoneCore`, `PhoneTasks`, `SerialWorker`, `SafetyGate`, `ScreenFormat`, `ScreenDigest` and observation comparison code execute unchanged. `ScriptedPhoneDriver` replaces Android device interfaces and models the baseline main-screen capture pattern: target verification, action revalidation, post-action read and up to four sparse-tree retries spaced 400 ms apart. Action receipts explicitly say `Fixture … accepted.`; character totals are suitable for comparisons using the same fixture, not claims about a real app's response length.

Baseline `EventClock` binds directly to Android `SystemClock`, `Looper` and `Object.wait`. The simulator reproduces its 1500 ms first-event deadline, 300 ms quiet interval and 3000 ms total cap. At a deadline tie it delivers events before checking the deadline; Android scheduling does not guarantee this ordering. The suite does not execute Android `EventClock`, Binder, native input readback, OCR, screenshots, background screens or platform scheduling, and cannot establish real-device speed or error rates.

The driver's wait policy is replaceable. To compare runtime wait changes, connect the new pure Kotlin predicate to this clock while preserving scenario events and postconditions. Re-running the frozen baseline adapter alone cannot measure changes to the Android driver. Batched or fast model execution likewise needs its real entry point connected; simply decreasing scripted requests is not evidence.
