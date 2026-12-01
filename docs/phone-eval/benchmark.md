# 手机操控离散事件基准

[English](benchmark.en.md) · [评测流程](README.md)

这组 JVM 基准把确定的设备屏幕、无障碍事件和模型指令脚本交给生产 `PhoneCore`，记录可重复的计数。十道题覆盖搜索、填表、开关、翻页、开屏弹窗、慢换页、持续事件、同名按钮、键盘遮挡和中途确认。

## 运行与基线

已有 Android JVM CI 会执行 `PhoneDeviceBenchmarkTest`，并上传 `phone-device-benchmark` artifact。只跑这组测试：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDeviceBenchmarkTest' \
  -x :app:compileFlutterBuildArm64Debug
```

需要仓库正常 Android JVM 环境（JDK、Android SDK、Flutter 插件与 Gradle）。报告写到 `app/build/reports/phone-benchmark/current.tsv`；测试逐字比对 `app/android/app/src/test/resources/phone/benchmark-baseline.tsv`。报告按场景 ID 排序，不含时间戳或机器性能数据；基线不匹配时仍保存当前报告，供审阅差异。

初始基线使用 `04aab0ac3010f69118dc5e4fcdb83ea30426a253` 的生产代码。更新基线前，先解释每个计数变化及场景断言是否仍覆盖原目标；CI 不会自动接受新数字。

## 指标口径

| 列 | 计数范围 |
|---|---|
| `model_calls` | 脚本模型实际生成并发出的请求数；每个请求生成一个工具调用，不含最终自然语言总结 |
| `screen_reads` | 模拟设备的树捕获次数，含 `target` 复核、动作前重新定位、动作后读取、稀疏树重试；不等于返回给模型的屏幕数 |
| `wait_ms` | 假时钟推进的设备等待，含动作后静默等待、稀疏树重试及 `PhoneCore` 启动后的 `env.sleep` |
| `output_chars` | 真实 `ToolOutput.text.length` 之和（UTF-16 代码单元），含模拟驱动的固定动作回执；不含工具目录、历史重发和模型生成文本 |
| `user_wait_ms` | 真实审批路径调用模拟 `UserGate` 时推进的时间；独立于 `wait_ms` |
| `elapsed_ms` | 假时钟从开始到结束的差，含模型、捕获、动作、等待和用户时间；不是机器挂钟耗时 |
| `confirmations` | `SafetyGate` 实际请求确认的次数 |

模型只接收工具返回的文字，使用公开的屏幕 ID 和元素 ID；差异屏按现有编号约定继承未变化元素。目标同名时脚本必须给出明确的次序。每个设备转移会核对实际动作、控件的 `viewId`、输入内容和提交标志，错误选择会使基准失败，不能靠少做动作得到更好的数字。

## 固定输入与覆盖边界

所有延迟都是**合成夹具输入**。每次模型生成默认推进 200 ms，每次捕获推进 5 ms，每个动作派发推进 20 ms；慢换页的最后一次模型生成推进 500 ms，中途确认推进 700 ms。这些数值没有真机测量含义。事件和新树相互独立：新树可以不发送事件，持续事件可以在新树已就绪后继续发生。

| 场景 | 特意保留的条件 |
|---|---|
| `search-results` | 搜索框聚焦、键盘出现、输入并提交、结果读取 |
| `form-submit` | 两个不同输入框，随后单独点击提交 |
| `toggle-setting` | 应用内开关更新树，完全不发无障碍事件 |
| `paged-list` | 三次逐页滚动，逐页检查最后一条结果 |
| `cold-start-popup` | 系统启动路径，900 ms 后出现广告，关闭后继续导航 |
| `slow-navigation` | 首个事件后仍是稀疏加载页；2300 ms 后树才就绪，需再次读屏 |
| `continuous-feed` | 每 100 ms 一次事件持续 4000 ms，等待达到上限 |
| `duplicate-buttons` | 两个可见的同名按钮，明确选择第二个 |
| `keyboard-obscures` | 输入后目标按钮消失，先返回收键盘，再点击 |
| `mid-task-confirmation` | 普通动作后再发出敏感发送动作，第二次确认等待 700 ms |

实际执行的是 `PhoneCore`、`PhoneTasks`、`SerialWorker`、`SafetyGate`、`ScreenFormat`、`ScreenDigest` 和屏幕比较逻辑。`ScriptedPhoneDriver` 替换 Android 设备接口；它复刻基底主屏的 `target`/动作前重新捕获、动作后读取，以及至多四次、每次 400 ms 的稀疏树重试。动作回执明确标成 `Fixture … accepted.`，因此字符数用于同夹具比较，不是某个真实应用的响应长度。

基底 `EventClock` 直接绑定 Android 的 `SystemClock`、`Looper` 与 `Object.wait`，本组测试使用其首事件 1500 ms、静默间隔 300 ms、总上限 3000 ms 的离散事件语义。事件与截止时刻相同时，模拟器先交付该时刻事件；真实 Android 调度不保证这个顺序。模拟器没有执行 Android `EventClock`、Binder、真实输入回读、OCR、截图、后台屏或平台线程调度，不能由此推出真机速度或错误率。

等待策略是模拟驱动的可替换参数。未来比较运行时等待优化时，应把新的纯 Kotlin 等待判据接入同一假时钟，保留场景事件和后置断言；只重跑这份基底等待适配器不会自动测到 Android 驱动的变化。模型批量/快档执行也需接上实际执行入口，不能直接把脚本的请求数改小。
