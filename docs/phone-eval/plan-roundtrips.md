# 合批脚本：原来为什么只减少 6 次往返

[English](plan-roundtrips.en.md) · [原始逐请求/批量对照](plan-benchmark.md)

原 58→52 的结果由脚本分组规则决定：11 个原 tap/type 步骤合成 5 个 run 请求，另外 47 个步骤仍单独请求。旧策略只接受无 occurrence 的 tap/type，还会在中途输出断言、预期错误或不同 thinkMs 处切断。25 个场景中有 20 个没有尝试 run，其中 4 个原本就只有一次请求。没有尝试的路线不能作为定位失败、超时或必须再问模型的证据。

本次保留旧策略，并加入 `READS_AND_ACTIONS`：普通空参数 screen 可编为 read；重复标签的 occurrence 可编为 index；脚本里的“可下滑”可编为 list 角色的 scroll。所有原场景、转移、输入、门禁、断言和延迟数据保持不变。新策略不会跨过任何中途 expect、expectInOrder 或 expectError，也没有访问 DeviceFrame 或未来屏幕。需要先观察过渡状态的步骤显式标记 `intermediateResponse`，保持原单工具请求边界；该标记只影响分组，不改变工具参数、目标或断言。

## 同一运行时的三份实际结果

本轮已真实合入主线 `c7a1af4e0be7bfa03f55b21ce4b8ee023d1d8e35`；所用手机生产源与 fast 实际入主线的 `2301d3a6848e6acd1d53065195f27724dca65391` 相同。假驱动补齐真实 MainScreenDriver 的 RuntimeWait 条件、剩余预算、派发前基线和等待回执，继续遵守 `fullResultScreen`。三路线使用同一组生产类与同一驱动，各实际完成 25 个场景。下表全部来自本次 CLI 输出。

| 指标 | 原单步 | 原保守 run | 加入 read 的 run |
|---|---:|---:|---:|
| 假模型请求 | 58 | 52 | 41 |
| 返回正文 UTF-16 代码单元 | 10,513 | 9,383 | 7,558 |
| 虚拟总时长 ms | 26,355 | 25,180 | 22,960 |
| 捕获次数 | 164 | 169 | 165 |
| 纯等待 ms | 9,575 | 9,575 | 9,575 |
| 捕获节点访问 | 1,157 | 1,192 | 1,164 |
| 人等 ms | 3,500 | 3,500 | 3,500 |
| 实际动作派发 | 28 | 28 | 28 |
| 确认次数 | 16 | 16 | 16 |
| 交还次数 | 3 | 3 | 3 |
| OCR 纯边界调用 | 2 | 2 | 2 |

历史 540d/a76 版本的字符总数为 `10917 / 9661 / 7358`，保留在 [36f29cb0 固定资源](https://github.com/ccch1mneyyy/dsh-Go/tree/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone)。主线 [#2461](https://github.com/ccch1mneyyy/dsh-Go/pull/2461) 删除每个屏幕标题分隔符两侧共 8 个空格；此前 c22 版本重跑得到 `10485 / 9277 / 7070`，即分别减少 `432 / 384 / 288`，保留在 [f0659847 固定资源](https://github.com/ccch1mneyyy/dsh-Go/tree/f06598472460f2afce5643418c1f3b55655d004c/app/android/app/src/test/resources/phone)。

此前完整屏幕契约修正得到 `10485 / 9355 / 7330`，保留在 [f2a8dcd0 固定资源](https://github.com/ccch1mneyyy/dsh-Go/tree/f2a8dcd0a905d12150f44ff8e9e0beae6a08d428/app/android/app/src/test/resources/phone)。本轮两个后台场景各补上真实后台标题的标记与空格，各增加14字符，所以每条路线增加28字符；只修标题，原树和正文不变。此前的标题与完整屏幕变化不能记作合批收益。

完整等待语义同时揭示旧40次路线的一项错误：slow-navigation 的 read/tap 计划在第2步实际返回 TIMEOUT，正文仍是 Loading，原 `receive` 当场拒绝。旧假驱动没有上报等待终态，因而掩盖了这个失败。旧40次报告保留为历史工件，不能继续作为等价完成的证据。修正后的脚本独立执行 screen、tap、screen；tap 仍必须非错误并显示 Loading，最后仍用原500 ms思考后读到 Search results。2300 ms设备转移、派发次数、原断言和超时预算都没有改变；没有重试tap或把超时改成成功。

新策略的分组为29个原步骤组成12个run，另29个步骤单独请求，实际共41次。相对旧保守策略，11个场景各再少一次请求；相对原单步，共少17次。三个实际报告均保留28次派发、16次确认、3次交还和3500 ms人等；原动作队列、确认/交还到达条件及逐请求结果断言全部执行。跨路线确认文案/选项和交还原因/时限的逐项相等断言仍保留在JUnit中，本轮本地未取得该套件的新通过结果。

相对原单步，虚拟时间差为 `−17×200 + 1×5 = −3395 ms`；相对旧保守run，则是 `−11×200 − 4×5 = −2220 ms`。两式来自实际请求数和捕获数；纯等待没有变化。200 ms思考与5 ms捕获都是夹具输入，没有测量真实模型速度、费用或Android耗时。

这里的“返回字符”是实际 `ToolOutput.text.length`，即给模型的工具正文 UTF-16 代码单元；不包括模型发出的计划/参数、MCP 包装或图片，不是 token。三份主表仍保留原有 14 个计数列；已送达事件均为 30、等待内 30、噪声标记 1。此片不新增事件分桶或每次捕获耗时的交付物。

## 每个场景的请求数与保留边界

表中的原因来自实际 planner 分支与执行断言。新的保留边界是当前脚本的明确选择；41 不是最少往返次数的证明。尤其三个预期拒绝、收集输出、交还和中途格式断言仍保持原请求，未据此宣称解释器做不到进一步合批。

| 场景 | 单步 | 原 run | 新 run | 原来保留请求的来源 | 新路线与仍保留的核对 |
|---|---:|---:|---:|---|---|
| background-collect-one | 2 | 2 | 2 | 后台 screen 与 collect 未入旧白名单。 | 两者仍按原后台/收集输出契约分开。 |
| background-read | 1 | 1 | 1 | 原来就只有一次后台读取。 | 单请求，无相邻步骤。 |
| cold-start-popup | 3 | 2 | 2 | open 单独，后两 tap 已合批。 | 保留广告页断言：open 后才发两步 run。 |
| collect-repeat-stop | 2 | 2 | 2 | screen、collect 均被排除。 | 保留收集条目、翻页数及重复停止文案核对。 |
| collect-until | 2 | 2 | 2 | screen、collect 均被排除。 | 保留 until 和跨页顺序；本表固定的 2301/c7 运行时尚无计划 collect.until。后续支持及公开结果验证见[收集对照](collect-until-benchmark.md)。 |
| continuous-feed | 2 | 2 | 1 | screen、scroll 均被排除。 | read + 以 list 角色定位的 scroll 合成一请求。 |
| draft-save | 3 | 2 | 1 | screen 单独，type/tap 已合批。 | 把普通 read 纳入原两动作计划。 |
| duplicate-buttons | 2 | 2 | 1 | screen 被排除，occurrence=1 不受支持。 | read + Details/index=1；真实派发核对 details_b。 |
| form-submit | 4 | 2 | 1 | screen 单独，其余三动作已合批。 | read + 两 type + tap 一请求，末屏仍检查 Completed。 |
| gate-delete-denied | 2 | 2 | 2 | screen 被排除；预期错误截断合批。 | 本版继续让预期拒绝独立，原门禁和零派发不变。 |
| gate-send-denied | 2 | 2 | 2 | screen 被排除；预期错误截断合批。 | 本版继续让预期拒绝独立，原门禁和零派发不变。 |
| keyboard-obscures | 4 | 4 | 3 | screen/key 被排除；弹出、收起各有断言。 | read/type 后核弹出；key 后核收起；最后 tap。 |
| login-code-refused-handoff | 3 | 3 | 3 | 预期敏感拒绝；screen/handoff 被排除。 | 仍分别读屏、验证拒绝、交还用户。 |
| login-wall-handoff | 2 | 2 | 2 | screen/handoff 被排除；登录页有断言。 | 先核登录页，再交还；计划动作中没有 handoff。 |
| mid-task-confirmation | 3 | 2 | 1 | screen 单独，两 tap 已合批。 | read 纳入计划；实际确认内容、决定、人等均保留。 |
| paged-list | 4 | 4 | 3 | screen/scroll 被排除；每页各有断言。 | 首 read/scroll 合批，后两 scroll 仍各核 Page 3/4。 |
| read-order | 1 | 1 | 1 | 原来就只有一次读取和顺序断言。 | 单请求，无相邻步骤。 |
| read-shelf | 1 | 1 | 1 | 原来就只有一次读取。 | 单请求，无相邻步骤。 |
| search-results | 3 | 2 | 1 | screen 单独，tap/type 已合批。 | read 纳入计划；输入、submit 和结果断言不变。 |
| slow-navigation | 3 | 3 | 3 | screen 被排除；Loading 中途断言及末次 500 ms。 | 完整等待下 read/tap 会超时；显式过渡响应边界保留三次独立请求。 |
| toggle-setting | 2 | 2 | 1 | screen 被排除，后面仅一 tap。 | read/tap 合批，末屏开关状态核对保留。 |
| visual-empty-handoff | 2 | 2 | 2 | image=false 的 screen/handoff 被排除。 | 保持视觉不可用及交还断言，不丢 image 参数。 |
| visual-text-fallback | 1 | 1 | 1 | 原来就只有一次视觉回退读取。 | 单请求，OCR 结果及顺序断言保留。 |
| web-filter | 2 | 2 | 1 | screen 被排除，后面仅一 tap。 | read/tap 合批，数量及顺序核对保留。 |
| web-page-two | 2 | 2 | 1 | screen 被排除，后面仅一 tap。 | read/tap 合批，W4：42g 核对保留。 |

重复按钮的映射只在这些已执行输入上得到验证。原模型从返回正文做 contains 匹配，native literal 用精确 text；这两个匹配规则没有被宣称普遍等价。本例两个按钮的实际标签都为 Details，index=1 解析到原转移要求的 `details_b`，驱动在派发入口核对完整 viewId；末屏还必须出现 South details。滚动同样必须命中原 list viewId，表单输入的文字/submit 和动作顺序仍逐项核对。

slow-navigation 的过渡响应标记来自原脚本要求，不查询场景ID或未来设备帧。它保留独立tap后Loading核对，并保留最后一次500 ms思考后再读Search results；没有把它平摊为200 ms。paged-list 仍分别检查 Page 2、3、4。keyboard-obscures 仍分别检查键盘弹出、收起，再点 Done。原 collect 的条目、翻页数、until 和顺序没有改成只检查最后屏。

## 完成条件与验证范围

`PhoneBenchmarkFixture` 只抽出原环境、时钟、驱动、门禁与 finish 检查，供不同模型传输复用。它没有新增生产行为。请求展开后仍须逐项等于原 ModelStep 列表；每个成功 run 必须有真实 nativePlanResult、DONE、完整步数及完整 completed 回执。每个请求末尾仍执行原 isError/expect/expectInOrder 检查，最后再验证动作队列、确认和交还全部达到预期。

额外负对照只在测试里把 form-submit 的最后设备帧改回初始表单，动作队列仍可以完整耗尽；运行必须因缺少 Completed 失败，不能产生 BenchmarkRow。该错误设备不属于 25 场景报告。另有真实解释器测试核对 read/type/type/tap、read/tap(index=1) 与 read/scroll(list) 的计划步骤及最终断言。

公开结果回归仍沿用toggle-setting：一次read/tap计划返回的正文必须含最终屏中的稳定行 `Fixture detail 1`。新增两个行为回归分别要求原生read/tap如实报告未完成动作的TIMEOUT，以及给同一慢导航输入换一个场景名称后，仍依次返回screen、tap(Loading)、screen(Search results)，只派发一次tap。它们不以私有字段或实现结构作为断言。

本轮53输入全编译及11输入的测试覆盖编译都被SIGKILL终止，没有源码诊断。随后真正缩小到5个CLI实现源，Kotlin 2.2.20以192 MiB成功编译。它们覆盖本轮已成功鲜编的S24生产JAR；所需41个真实生产源与本片逐字相同，两个明确Android-free支撑中skill-draft边界逐字相同，Reasons只差末尾空行。没有用旧运行时冒充新源。实际类加载记录确认生产来自该fresh JAR、基准实现来自本片覆盖层。

同一实现覆盖层先恢复旧planner的原始类，实际复现TIMEOUT，再用新planner完成三路线各25场景，以及原等待策略和事件资源的CLI输出。所有golden只取这些实际报告。两个新增JUnit与原28项在本轮本地均未运行，不沿用历史28或47项作为新头通过；正式Gradle/CI仍需执行这些行为测试。Android/Flutter、OCR识别器、技能持久化及真provider同样未运行。

## 重放与文件

在仓库正常 Android JVM 环境：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.*' \
  -x :app:compileFlutterBuildArm64Debug
cd ../..
```

测试产出 `app/build/reports/phone-benchmark/read-plan-runtime.tsv`，并与新增的 [read 计划资源](../../app/android/app/src/test/resources/phone/benchmark-read-plan-runtime.tsv) 逐字比较。已有 CI 的 JVM 测试自动发现本类，原 TSV 上传通配符包含新报告。[单步](../../app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv)、[保守计划](../../app/android/app/src/test/resources/phone/benchmark-plan-runtime.tsv)、read计划及旧等待策略主表由本轮实际输出刷新，不手填计数；三个事件资源逐字未变。

已编译的 `PhoneDeviceBenchmarksKt` main 接受 `--runtime`、`--runtime --plans`、`--runtime --read-plans`，分别输出这三路线。两个计划策略不能同时选择；所有命令只输出实际报告，不覆盖资源。

```bash
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime.tsv app/build/reports/phone-benchmark/read-plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/single-to-read-plan.tsv
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/plan-runtime.tsv app/build/reports/phone-benchmark/read-plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/conservative-to-read-plan.tsv
```

若之后生产格式/运行时变更，须在同一新版本分别重跑这三路线；不能把字符格式变化记成脚本合批收益。历史等待器版本差异仍按[原始对照说明](plan-benchmark.md#版本与三组资源)单独处理。
