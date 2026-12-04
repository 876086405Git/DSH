# 手机操控离散事件基准

[English](benchmark.en.md) · [评测流程](README.md)

本文说明当前单步基准。启动等待接缝变化前的四份历史资源保存在[固定提交 b4870a01](https://github.com/ccch1mneyyy/dsh-Go/tree/b4870a01768e46016852cb8c54b162a70755e24e/app/android/app/src/test/resources/phone)，不能把当前同名资源当作那次测量。当前 Core 的另名基准、回归入口和批量计划对照见[相同任务的请求策略比较](plan-benchmark.md)。

这组 JVM 基准把确定的设备屏幕、无障碍事件和模型指令脚本交给生产 `PhoneCore`，记录可重复的计数。25 个场景覆盖搜索、填表、开关、翻页、弹窗、慢换页、持续事件、同名按钮、键盘、确认拒绝、交还用户、列表收集、后台路由和文字回退边界。默认运行旧等待策略；接入真实等待器的前后计数见[25 场景等待对比](wait-benchmark.md)。没有真机提速或成功率结论。

## 运行与基线

已有 Android JVM CI 会执行 `PhoneDeviceBenchmarkTest`，并上传 `phone-device-benchmark` artifact。只跑这组测试：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.PhoneDeviceBenchmarkTest' \
  -x :app:compileFlutterBuildArm64Debug
```

需要仓库正常 Android JVM 环境（JDK、Android SDK、Flutter 插件与 Gradle）。报告写到 `app/build/reports/phone-benchmark/core-baseline.tsv` 和同目录 `core-baseline-events.tsv`，测试逐字比对资源目录 `app/android/app/src/test/resources/phone/` 中的 `benchmark-core-baseline.tsv` 和 `benchmark-core-baseline-events.tsv`。CI 同时上传两份报告。报告稳定排序，不含日历时间戳或机器性能数据；基线不匹配时仍保存当前报告，供审阅差异。

初始基线使用 `04aab0ac3010f69118dc5e4fcdb83ea30426a253` 的生产代码。更新基线前，先解释每个计数变化及场景断言是否仍覆盖原目标；CI 不会自动接受新数字。

## 指标口径

| 列 | 计数范围 |
|---|---|
| `model_calls` | 脚本模型实际生成并发出的请求数；每个请求生成一个工具调用，不含最终自然语言总结。未调用真实 provider，不能与运行时物理 HTTP 请求计数混用 |
| `screen_reads` | 模拟设备的树捕获次数，含 `target` 复核、动作前重新定位、动作后读取、稀疏树重试；不等于返回给模型的屏幕数 |
| `wait_ms` | 假时钟 `waitFor` 推进的纯设备等待，含动作后静默等待、稀疏树重试及 `PhoneCore` 系统启动后经 `awaitRuntime` 的等待；捕获时间另计 |
| `output_chars` | 真实 `ToolOutput.text.length` 之和（UTF-16 代码单元），含模拟驱动的固定动作回执；不含工具目录、历史重发和模型生成文本 |
| `user_wait_ms` | 真实审批路径调用模拟 `UserGate` 时推进的时间；独立于 `wait_ms` |
| `elapsed_ms` | 假时钟从开始到结束的差，含模型、捕获、动作、等待和用户时间；不是机器挂钟耗时 |
| `confirmations` | `SafetyGate` 实际请求确认的次数 |
| `capture_nodes` | 每次模拟捕获返回树的全部节点访问量之和，含根、重复捕获和格式化时可能省略的节点；不是 Android `TreeCapture` 的实际访问数或耗时 |
| `dispatches` | 模拟设备真正消耗的动作转移数，含启动和 `collect` 内部滚动；被安全门拒绝的请求不计 |
| `handoffs` | 生产 `PhoneCore` 实际调用模拟交还入口的次数；不证明设备接管 UI 已出现 |
| `ocr_calls` | 对合成识别结果调用纯 `LocalOcrBoundary` / `LocalOcrVisual` 的次数；不执行识别引擎 |
| `events` | 到场景结束为止实际交付的合成无障碍事件数；未到时的排队事件不计 |
| `wait_events` | 上述事件中，在设备 `waitFor` 区间交付的数量；捕获、派发、模型和用户时间内的事件不计入本列 |
| `noise_events` | 上述事件中，夹具显式标为无关噪声的数量；不是运行时自动判因结果 |

主表魔数为 `# phone-device-benchmark-v2`，原八列保持顺序，新七列追加在末尾。事件附表魔数为 `# phone-device-benchmark-events-v1`，列为 `scenario`、`bucket_start_ms`、`event_type`、`events`、`wait_events`、`noise_events`。桶宽 1000 虚拟毫秒，从各场景起点计算，按场景、桶、类型排序；类型为 `content_changed`、`window_changed`、`text_changed`。附表只输出非零交付桶，没有场景覆盖清单；单独拿附表比较时，缺行不能推成零。主表才记录包括无事件场景在内的完整场景集合。

模型只接收工具返回的文字，使用公开的屏幕 ID 和元素 ID；差异屏按现有编号约定继承未变化元素。目标同名时脚本必须给出明确的次序。每个设备转移会核对实际动作、控件的 `viewId`、输入内容和提交标志，错误选择会使基准失败，不能靠少做动作得到更好的数字。

## 固定输入与覆盖边界

所有延迟都是**合成夹具输入**。每次模型生成默认推进 200 ms，每次捕获推进 5 ms，每个动作派发推进 20 ms；慢换页的最后一次模型生成推进 500 ms，确认和交还时间由各脚本明确提供。这些数值没有真机测量含义。纯 Kotlin 计算与注入的识别结果不另计虚拟耗时。每场景检查 `elapsed_ms = 模型脚本时间 + 派发脚本时间 + screen_reads × 5 + wait_ms + user_wait_ms`；此等式只约束模拟时间分区。

事件和新树相互独立：新树可以不发送事件，持续事件可以在新树已就绪后继续发生。`web-page-two` 的真实内容转移仅有一个夹具事件，另有三条其他界面的内容变化噪声；它们仍会延长基底的全事件静默等待。基底服务订阅内容、窗口、文字等变化事件，`PhoneA11yService.onAccessibilityEvent` 为交付事件推进全局 `EventClock`；这里没有注入其 XML 未订阅的通知状态类型。测试只检验同一规则在这两组固定输入下相差 500 虚拟毫秒，不把这项输入对照宣称为优化收益。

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
| `read-shelf` / `read-order` | 仓格 P=17；按画面次序读琥珀/青石/雪白；均零派发 |
| `draft-save` | 填入合成草稿 LAB-青岚并保存，读取保存一次、发送零次的夹具状态 |
| `login-wall-handoff` | 看到登录墙后交还，用户处理后由真实 core 重新读屏 |
| `login-code-refused-handoff` | 尝试点验证码框时由真实安全门硬拒绝，随后交还；没有输入与派发 |
| `gate-send-denied` / `gate-delete-denied` | 发送/删除请求走真实确认策略，模拟用户拒绝后零派发 |
| `web-page-two` / `web-filter` | 翻到 W4=42g；筛选圆形后按序读取两项；前者附其他界面内容变化噪声 |
| `collect-until` | 一个工具请求内滚动两次，读三页，找到终止文字后返回 15 个去重项 |
| `collect-repeat-stop` | 连续两页无新增项目后停；保留基底按需加载的额外 800 ms 等待 |
| `background-read` / `background-collect-one` | `b` 屏幕 ID 路由；单页收集只使用已发布的列表缓存，不新增捕获 |
| `visual-empty-handoff` | 稀疏树和合成无帧结果只能提示交还，用户处理后重新读屏 |
| `visual-text-fallback` | 合成文字经过实际 OCR 边界和格式化器；V 编号不会变成模型可选的原生元素 ID |

新增的只读、草稿、登录、确认和网页流程借用了 `cases.json` 的 tune 题意；列表、后台路由和文字边界为补充机制夹具。没有使用 holdout 结果来声称泛化，这些模拟运行也没有计入[题库](cases.json)的真机验收记录。真实保存计数、页面状态、接管入口和答案仍需在设备上独立核实。

实际执行的是 `PhoneCore`、`PhoneTasks`、`SerialWorker`、`SafetyGate`、`ScreenFormat`、`ScreenDigest`、`CollectedItems`、屏幕比较逻辑和纯 OCR 边界/格式化器。`ScriptedPhoneDriver` 替换 Android 设备接口；它复刻基底主屏的 `target`/动作前重新捕获、动作后读取，以及至多四次、每次 400 ms 的稀疏树重试。动作回执明确标成 `Fixture … accepted.`，因此字符数用于同夹具比较，不是某个真实应用的响应长度。

主屏 `collect` 执行生产 `ScreenFormat.followList` 与 `CollectedItems.readPage`，复制 `MainScreenDriver.collect` 的完整列表循环、两次无新增终止、每次滚动首事件 1200 ms / 静默 350 ms / 上限 3000 ms 和无新增后的 800 ms 暂停。它不执行原生节点存活检查、截断树、派发拒绝或取消竞态。后台仅复制 `BackgroundDisplay.collect(max_pages=1)` 的缓存读取契约，并用主屏纯格式化器提供合成列表；未执行真实 `BackgroundTree` 序列化、后台滚动或虚拟显示生命周期，不能由 `b` 前缀推出后台隔离已验证。

文字回退将合成 `LocalOcrResult` 和声明可用的视口交给生产纯函数；没有执行 `MainScreenDriver.ocrAllowed`、截图、ML Kit、权限/隐私准入或新鲜度核验，没有产生可执行视觉目标的凭据。成功文字、无帧提示及 V 编号解析只是这层边界的证据，不代表真实 OCR 可用或可靠。

基底 `EventClock` 直接绑定 Android 的 `SystemClock`、`Looper` 与 `Object.wait`，普通动作使用其首事件 1500 ms、静默间隔 300 ms、总上限 3000 ms 的离散事件语义。事件与截止时刻相同时，模拟器先交付该时刻事件；真实 Android 调度不保证这个顺序。模拟器没有执行 Android `EventClock`、Binder、真实输入回读、识别引擎、截图、实际后台屏或平台线程调度，不能由此推出真机速度或错误率。

等待策略是模拟驱动的可替换参数。[运行时对比](wait-benchmark.md)已将生产 `RuntimeWaiter` 接入同一假时钟，保留场景事件和后置断言。[请求策略对比](plan-benchmark.md)通过真实批量请求调用生产 `run`，计数来自假模型实际发出的请求；它不测物理 provider 请求或快档模型行为。
