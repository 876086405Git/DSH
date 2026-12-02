# 25 场景：真实等待器前后计数

[English](wait-benchmark.en.md) · [场景与指标口径](benchmark.md) · [通用比较器](compare.md)

本页保留主线已更新的等待策略对照；以下计数已在主线 `a76cbcdc8fe82133811e5fe99ede57ad6edaa1a8` 的生产源码上重新执行核对。启动等待入口变化前的历史页与四表见[固定提交 b4870a01](https://github.com/ccch1mneyyy/dsh-Go/blob/b4870a01768e46016852cb8c54b162a70755e24e/docs/phone-eval/wait-benchmark.md)。当前测试使用 `core-` 前缀报告和另名资源；同版本单步与批量计划见[请求策略比较](plan-benchmark.md)，不把生产版本变化归为请求合批收益。

在同一 25 场景、模型脚本、设备事件队列和目标断言下，将旧等待适配器替换为生产 `RuntimeWaiter`，得到下面的离散事件计数。两侧的模型请求、动作派发、确认、交还、用户时间、OCR 纯边界调用与输出字符逐场景相同。等待减少伴随更多捕获；列表收集的总时长保持原值。这些数字来自合成输入和假时钟。

## 源码与可重复入口

主线记录最初执行 `afd383e1ec63e472d8a24a00fcadea0745350c82` 中的 Core、[RuntimeWaiter](../../app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/runtime/RuntimeWaiter.kt) 与模拟驱动；本次固定 a76cbcdc 的生产源码重新执行后得到相同计数。派发前新观察基线和列表加载窗口延续 `08d2e7bcfcd19285e8caf189b5df64e4f56a85c6` 的修正。适配器实际调用 [ActionObservations / CollectionWaitPolicy](../../app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/a11y/ScreenObservation.kt)。动作与收集的旧策略保留 `04aab0ac3010f69118dc5e4fcdb83ea30426a253` 的等待语义；两侧启动均使用当前 Core 的等待接缝。历史提交中的旧表保留原版本含义。

`ScriptedPhoneDriver` 仍替代 Android 设备层；本次基线更新没有修改生产等待器。其新适配把每次 `read` 接到原来的捕获入口，保留最后一次捕获供动作结果或下一轮收集使用。全局按键没有派发前捕获，不能借用旧屏作为动作响应的证据；启动场景走真实 `PhoneCore.SystemApi`，由 Core 调用 `awaitRuntime`，模拟驱动再调用生产等待器，不再经过 `env.sleep`。启动的 `fixedFallback` 保留未观察到实际新树时的首次等待边界，不以早到事件和安静间隔代替页面变化。

在正常 Android JVM 工具链中执行：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDeviceBenchmarkTest' \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneWaitBenchmarkTest' \
  -x :app:compileFlutterBuildArm64Debug
```

报告目录为仓库根的 `app/build/reports/phone-benchmark/`：`core-baseline.tsv` / `core-baseline-events.tsv` 是旧策略，`core-runtime.tsv` / `core-runtime-events.tsv` 是真实等待器。测试先写报告，再逐字核对四份资源基准；候选数字改变会失败。CI 随后调用已有比较器，生成 `core-wait-comparison.tsv` 和 `core-wait-event-comparison.tsv`，连同四份报告上传同一 artifact。从仓库根也可单独运行：

```bash
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-baseline.tsv app/build/reports/phone-benchmark/core-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/core-wait-comparison.tsv
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-baseline-events.tsv app/build/reports/phone-benchmark/core-runtime-events.tsv --format tsv --output app/build/reports/phone-benchmark/core-wait-event-comparison.tsv
```

离散基准的 Kotlin main 接受 `--runtime` 选择新策略、`--events` 选择事件表；无参数仍输出旧策略主表。资源目录的 [benchmark-core-runtime.tsv](../../app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv) 与 [benchmark-core-runtime-events.tsv](../../app/android/app/src/test/resources/phone/benchmark-core-runtime-events.tsv) 由实际执行生成。

## 逐场景计数

`model_calls` 是一请求一工具的脚本轮次，未调用真实 provider；不是运行时物理 HTTP 请求数。字符为实际工具文本的 UTF-16 长度。所有时长单位为虚拟毫秒，每次捕获固定 5 ms。

| 场景 | 脚本请求数（两侧） | 读屏数 前→后 | 等待 ms 前→后 | 输出字符（两侧） | 总时长 ms 前→后 |
|---|---:|---:|---:|---:|---:|
| `background-collect-one` | 2 | 1 → 1 | 0 → 0 | 303 | 405 → 405 |
| `background-read` | 1 | 1 → 1 | 0 → 0 | 190 | 205 → 205 |
| `cold-start-popup` | 3 | 10 → 14 | 1730 → 1320 | 623 | 2440 → 2050 |
| `collect-repeat-stop` | 2 | 5 → 9 | 1660 → 1640 | 498 | 2125 → 2125 |
| `collect-until` | 2 | 5 → 9 | 860 → 840 | 678 | 1325 → 1325 |
| `continuous-feed` | 2 | 4 → 6 | 3000 → 170 | 401 | 3440 → 620 |
| `draft-save` | 3 | 7 → 11 | 760 → 350 | 618 | 1435 → 1045 |
| `duplicate-buttons` | 2 | 4 → 6 | 380 → 175 | 393 | 820 → 625 |
| `form-submit` | 4 | 10 → 16 | 1140 → 525 | 738 | 2050 → 1465 |
| `gate-delete-denied` | 2 | 2 → 2 | 0 → 0 | 199 | 710 → 710 |
| `gate-send-denied` | 2 | 2 → 2 | 0 → 0 | 208 | 810 → 810 |
| `keyboard-obscures` | 4 | 8 → 14 | 1140 → 720 | 776 | 2040 → 1650 |
| `login-code-refused-handoff` | 3 | 3 → 3 | 0 → 0 | 461 | 1315 → 1315 |
| `login-wall-handoff` | 2 | 2 → 2 | 0 → 0 | 423 | 1310 → 1310 |
| `mid-task-confirmation` | 3 | 7 → 11 | 760 → 545 | 481 | 2135 → 1940 |
| `paged-list` | 4 | 10 → 16 | 1140 → 525 | 829 | 2050 → 1465 |
| `read-order` | 1 | 1 → 1 | 0 → 0 | 157 | 205 → 205 |
| `read-shelf` | 1 | 1 → 1 | 0 → 0 | 190 | 205 → 205 |
| `search-results` | 3 | 7 → 11 | 760 → 350 | 620 | 1435 → 1045 |
| `slow-navigation` | 3 | 9 → 8 | 1980 → 1970 | 509 | 2945 → 2930 |
| `toggle-setting` | 2 | 4 → 5 | 1500 → 100 | 322 | 1940 → 545 |
| `visual-empty-handoff` | 2 | 2 → 2 | 0 → 0 | 357 | 910 → 910 |
| `visual-text-fallback` | 1 | 1 → 1 | 0 → 0 | 289 | 205 → 205 |
| `web-filter` | 2 | 4 → 6 | 380 → 175 | 343 | 820 → 625 |
| `web-page-two` | 2 | 4 → 6 | 880 → 170 | 311 | 1320 → 620 |

## 计数解释与时间守恒

`wait_ms` 沿用 `BenchmarkClock.waitFor` 的纯设备等待口径。生产 `RuntimeWaitResult.waitMs` 包含读屏耗时，不能把它再作为独立等待与读屏相加。`wait_events` 只记 `waitFor` 内的交付，读屏期间交付的事件仍不属于此列。每场景都核对：

```text
elapsed_ms = 模型脚本时间 + 派发脚本时间 + screen_reads × 5 + wait_ms + user_wait_ms
```

两侧只替换等待策略，因此差值还满足 `Δelapsed_ms = 5 × Δscreen_reads + Δwait_ms`。

- 普通单次变更（如 `duplicate-buttons`）多读 2 次，等待少 205 ms，总时长少 195 ms。不是把新增捕获免费化。
- `cold-start-popup` 的启动已接入 Core 的实际等待。与采用固定启动等待的旧记录相比，两种策略各多读 3 次、少等 230 ms，总时长各少 215 ms；动作、确认、输出字符和总事件数不变。运行时策略的最后一条事件从 2000 ms 桶移到 1000 ms 桶，不代表事件被删去。
- `collect-until` 与 `collect-repeat-stop` 均多读 4 次；等待各少 20 ms，恰被 20 ms 捕获替代，总时长不变。生产 `CollectionWaitPolicy` 禁止凭两次相同条目提前结束，重复页的加载窗口也保留。
- `toggle-setting` 没有无障碍事件；动作后新树已变，实际等待器经两次一致观察完成确认。静默树更新本身仍不会唤醒 `awaitChange`。
- `continuous-feed` 在原目标内容已经读到后较早结束。原侧交付 30 个事件，新侧交付 2 个，剩余事件在任务结束后尚未发生；这不证明系统总事件数减少。`web-page-two` 同理，后两条夹具噪声还未交付。
- `slow-navigation` 仍先返回加载页，随后同一模型步骤再次读到结果；没有把加载占位符当最终成功，也未少发请求。

下面仅把这 25 个固定夹具相加，便于核账；它不是应用流量权重、平均成功率或设备性能估计。

| 指标 | 前 | 后 | 差值 |
|---|---:|---:|---:|
| `model_calls` | 58 | 58 | +0 |
| `screen_reads` | 114 | 164 | +50 |
| `wait_ms` | 18070 | 9575 | -8495 |
| `output_chars` | 10917 | 10917 | +0 |
| `user_wait_ms` | 3500 | 3500 | +0 |
| `elapsed_ms` | 34600 | 26355 | -8245 |
| `confirmations` | 16 | 16 | +0 |
| `capture_nodes` | 786 | 1157 | +371 |
| `dispatches` | 28 | 28 | +0 |
| `handoffs` | 3 | 3 | +0 |
| `ocr_calls` | 2 | 2 | +0 |
| `events` | 60 | 30 | -30 |
| `wait_events` | 60 | 30 | -30 |
| `noise_events` | 3 | 1 | -2 |

## 覆盖边界

两种策略都由真实 `PhoneCore`、安全门、格式化器与同一脚本驱动；每一步仍核动作、目标、输入、提交标志与工具文字断言。正序/逆序运行得到相同主表和事件表。时钟适配覆盖静默更新不唤醒、取消、过期截止和捕获期间到达的事件；不能在读屏之后重新取游标而丢掉该事件。

捕获树、派发及时间成本仍是合成夹具。`capture_nodes` 只记录每次模拟捕获返回树的节点访问；没有 Android 树捕获、Binder、真实输入回读、虚拟显示或识别引擎的实测。完整 Android/Flutter 构建和真机效果需要各自证据。后台单页缓存和纯 OCR 两类场景不执行新主屏等待器，保持原值是覆盖边界的一部分。

前后主表覆盖相同的完整场景集合；事件表只列已交付桶。比较器对缺桶保留 `missing`，不能把较早结束后的缺行填零。未知真实模型用量也不能由这些脚本轮次补齐。若等待器、适配边界或夹具输入改变，必须重跑两侧并解释变化后再更新基准。
