# 相同 25 个任务：逐请求与 run 批量计划

[English](plan-benchmark.en.md) · [历史等待对比](wait-benchmark.md) · [指标口径](benchmark.md) · [比较器](compare.md)

[逐场景原因与扩大脚本后的三路线重放](plan-roundtrips.md)

本文数字与 47 项验证记录属于下述 a76 固定历史版本，资源按 [36f29cb0 快照](https://github.com/ccch1mneyyy/dsh-Go/tree/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone)读取；最新主线的三路线重新执行结果见[合批脚本说明](plan-roundtrips.md)。

这组对照把相同的 25 个任务交给同一生产 `PhoneCore`、`PhoneInterpreter`、等待器与设备夹具，只改变假模型发出请求的方式。一次 `run` 请求可以包含多个动作，模型计数在实际请求生成入口递增。没有预设或改写报告中的 `model_calls`。

主线 `a76cbcdc8fe82133811e5fe99ede57ad6edaa1a8` 合入 `run` 后，重新编译其真实生产源码，分别执行逐请求和批量路线，各完成25个场景。下面三列与全部14项指标均来自这次重新执行；两张主表恰与此前固定 e042 的结果逐字相同，并非用旧表替代本轮运行。所有生产编译输入与该主线逐字一致，测试请求控制器和设备夹具保持相同。

## 实际计数

25 场景实际执行得到 58→52 次假模型请求，减少6次；5个场景合批，另外20个保留原请求。捕获增加5次，纯等待保持9575 ms。全部28次动作、16次确认、3次交还、3500 ms人等不变；确认文案/选项与交还原因/时限也逐项相同。比较确认内容时仅去掉两次独立任务的 owner 身份。

| 指标 | 当前 Core 单步 | 同版本批量 | 后−前 |
|---|---:|---:|---:|
| 假模型请求 | 58 | 52 | -6 |
| 捕获次数 | 164 | 169 | +5 |
| 纯等待 ms | 9,575 | 9,575 | +0 |
| UTF-16 字符 | 10,917 | 9,661 | -1,256 |
| 人等 ms | 3,500 | 3,500 | +0 |
| 虚拟总时长 ms | 26,355 | 25,180 | -1,175 |
| 确认次数 | 16 | 16 | +0 |
| 捕获节点访问 | 1,157 | 1,192 | +35 |
| 实际动作派发 | 28 | 28 | +0 |
| 交还次数 | 3 | 3 | +0 |
| OCR 纯边界调用 | 2 | 2 | +0 |
| 已送达事件 | 30 | 30 | +0 |
| 等待内事件 | 30 | 30 | +0 |
| 已送达噪声标记事件 | 1 | 1 | +0 |

虚拟总时长的 −1175 ms 可完全归因于 `−6×200 + 5×5`：少6次假模型思考，增加5次捕获。没有纯等待、人等或动作数的收益，不能据此估算真实模型延迟、费用或真机提速。原始主表见[当前单步](https://github.com/ccch1mneyyy/dsh-Go/blob/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv)与[批量计划](https://github.com/ccch1mneyyy/dsh-Go/blob/36f29cb01f205705782def92090e0e53e57e4e60/app/android/app/src/test/resources/phone/benchmark-plan-runtime.tsv)。

### 逐场景：单步→批量

| 场景 | 请求 | 捕获 | 纯等待 ms | UTF-16 字符 | 虚拟总时长 ms |
|---|---:|---:|---:|---:|---:|
| background-collect-one | 2→2 | 1→1 | 0→0 | 303→303 | 405→405 |
| background-read | 1→1 | 1→1 | 0→0 | 190→190 | 205→205 |
| cold-start-popup | 3→2 | 14→15 | 1320→1320 | 623→396 | 2050→1855 |
| collect-repeat-stop | 2→2 | 9→9 | 1640→1640 | 498→498 | 2125→2125 |
| collect-until | 2→2 | 9→9 | 840→840 | 678→678 | 1325→1325 |
| continuous-feed | 2→2 | 6→6 | 170→170 | 401→401 | 620→620 |
| draft-save | 3→2 | 11→12 | 350→350 | 618→378 | 1045→850 |
| duplicate-buttons | 2→2 | 6→6 | 175→175 | 393→393 | 625→625 |
| form-submit | 4→2 | 16→17 | 525→525 | 738→375 | 1465→1070 |
| gate-delete-denied | 2→2 | 2→2 | 0→0 | 199→199 | 710→710 |
| gate-send-denied | 2→2 | 2→2 | 0→0 | 208→208 | 810→810 |
| keyboard-obscures | 4→4 | 14→14 | 720→720 | 776→776 | 1650→1650 |
| login-code-refused-handoff | 3→3 | 3→3 | 0→0 | 461→461 | 1315→1315 |
| login-wall-handoff | 2→2 | 2→2 | 0→0 | 423→423 | 1310→1310 |
| mid-task-confirmation | 3→2 | 11→12 | 545→545 | 481→298 | 1940→1745 |
| paged-list | 4→4 | 16→16 | 525→525 | 829→829 | 1465→1465 |
| read-order | 1→1 | 1→1 | 0→0 | 157→157 | 205→205 |
| read-shelf | 1→1 | 1→1 | 0→0 | 190→190 | 205→205 |
| search-results | 3→2 | 11→12 | 350→350 | 620→377 | 1045→850 |
| slow-navigation | 3→3 | 8→8 | 1970→1970 | 509→509 | 2930→2930 |
| toggle-setting | 2→2 | 5→5 | 100→100 | 322→322 | 545→545 |
| visual-empty-handoff | 2→2 | 2→2 | 0→0 | 357→357 | 910→910 |
| visual-text-fallback | 1→1 | 1→1 | 0→0 | 289→289 | 205→205 |
| web-filter | 2→2 | 6→6 | 175→175 | 343→343 | 625→625 |
| web-page-two | 2→2 | 6→6 | 170→170 | 311→311 | 620→620 |

### 拒绝对照：保留确认与零派发

这两个额外对照故意把单个危险动作装入 run，实际结果均为 DENIED、stopped_at=1。它们仍各确认一次，保留原拒绝文案断言且零派发；请求不减少，多一次捕获。它们不计入上面的25场景总计。

| 场景 | 请求 | 捕获 | 人等 ms | 字符 | 虚拟总时长 ms |
|---|---:|---:|---:|---:|---:|
| gate-delete-denied | 2→2 | 2→3 | 300→300 | 199→461 | 710→715 |
| gate-send-denied | 2→2 | 2→3 | 400→400 | 208→479 | 810→815 |

两组的已送达事件总数均为30，等待内事件30，噪声标记事件1；没有减噪结论。对应事件桶会随请求时序移动，CI保留完整事件差异表。

## 版本与三组资源

| 组 | 固定源码 | 资源文件 |
|---|---|---|
| 历史等待对照 | [S08 固定提交 b4870a01](https://github.com/ccch1mneyyy/dsh-Go/tree/b4870a01768e46016852cb8c54b162a70755e24e/app/android/app/src/test/resources/phone) | 该提交中的 `benchmark-baseline.tsv`、`benchmark-events-baseline.tsv`、`benchmark-runtime.tsv`、`benchmark-runtime-events.tsv` |
| 当前 Core 单步 | 主线 `a76cbcdc8fe82133811e5fe99ede57ad6edaa1a8`，同一 25 场景；与原 e042 结果逐字相同 | `benchmark-core-baseline.tsv` / `benchmark-core-baseline-events.tsv`，以及 `benchmark-core-runtime.tsv` / `benchmark-core-runtime-events.tsv` |
| 当前 Core 批量 | 同一 a76cbcdc 主线、同一 runtime 等待策略与驱动 | `benchmark-plan-runtime.tsv` / `benchmark-plan-runtime-events.tsv` |

文件都在各自提交的 `app/android/app/src/test/resources/phone/`。历史四表按固定 S08 提交读取。主线已经更新其同名资源中的冷启动记录，本片保留这些主线内容；当前回归使用另名 golden，历史来源不随之重标。Core 在 S08 后把启动等待从 `env.sleep` 改接真实 `awaitRuntime`；单步组需要先体现这项版本变化，再和同版本批量组比较。不能把历史 S08 与新批量表直接相减后全部归因为批量化。

实际核对两种等待策略的历史与当前单步表，均只有 cold-start-popup 改变。其 runtime 组从历史到当前单步再到批量，捕获为 `11→14→15`，纯等待 `1550→1320→1320` ms，虚拟总时长 `2265→2050→1855` ms。前一段 −215 ms 属于启动等待入口变化；后一段 −195 ms 才是本次同版本请求分组的差值。其他24个场景的历史和当前单步计数保持不变。

e042 增加的计划生命周期完成器也在当前生产路径中。该夹具不调用 skill resolver，使用 `PhoneEnv.recordPlanRun` 的默认空实现；普通计划没有挂载 skill invocation。本基准不测技能持久化、原生注册表排队或学习写盘。

## 合批规则与保真的内容

`PhonePlanRequests` 的默认 `ACTIONS_ONLY` 策略只组合连续的 tap/type，且中间步骤不能有 `expect`、`expectInOrder` 或预期错误检查。请求展开后必须与原脚本步骤列表完全相同；最后一步继续交给原 `ScriptedPhoneModel.receive` 检查。成功的计划还必须有真实 `nativePlanResult`、DONE 结果、完整步骤数和完整回执。

每个请求仍执行脚本规定的假模型思考时间。合批要求各步骤的该值相同，一批只消耗一次；本批可合并动作都为 200 ms。脚本中的 500 ms 慢页面观察保持单独请求。

选择器来自原模型脚本的 literal 文本，没有访问未来 `DeviceFrame`，也没有把旧屏编号带到新屏。草稿脚本的 `输入框 草稿` 是可见角色加标签，转换为 `role=input, text=草稿`；输入文字、submit 参数不变。真实解释器在每一步的新观察上解析目标，设备夹具仍逐项核对 viewId、输入、submit、按键和动作顺序。

键盘弹出/收起、Loading、逐页列表、重复按钮的 occurrence、确认拒绝、handoff 和 collect 保持原请求。所有原确认/拒绝决策、人等时长、目标断言和转移队列继续执行。没有为了降低次数移除中间核验，也没有把“工具已返回”当用户后置验证。

## 时间与计数的解释

`model_calls` 是假模型实际发出的请求数，一次请求对应一次真实 `PhoneCore.call`；不是网络 provider 的物理请求数。`output_chars` 统计实际 `ToolOutput.text.length`，即返回给模型的工具正文 UTF-16 代码单元；不含模型发出的计划或参数 JSON、MCP 包装、图片字节，也不是 token 数。设备捕获每次推进 5 ms，派发和模型时长也是夹具输入，均不能作为真机速度测量。

每个场景检查同一个守恒式：

\[
E = \sum_{r\in R} \mathrm{think}_r + \sum_{a\in A}\mathrm{dispatch}_a + 5C + W + U.
\]

其中 C 为实际捕获次数，W 为 `BenchmarkClock.waitFor` 累计的纯等待，U 为实际确认/交还路径推进的人等。`RuntimeWaiter` 内部返回的等待区间包含捕获时间，所以不能再叠加到 W。这个 driver 没有实现完整的 `withRuntimeWait` 阶段上报，native 步骤中的默认 wait_ms 不参与本表计算。

事件表仍记录实际已送达的合成事件及 1000 ms 时间桶。减少请求会改变观察窗口和事件送达时刻；未在任务完成前送达的事件不能据此宣称已被消噪。全部场景继续使用原事件队列和噪声标记。

## 运行与报告

本次对固定 a76cbcdc 主线重新进行 Android-free JVM 编译，运行 47 项测试全部通过，六份直接执行报告、JUnit报告与当前资源逐字一致；五次实际比较器调用均通过。原 e042 与本次主线的单步、批量报告分别比较，全部指标差值均为零。没有运行完整 Gradle/Flutter 或真机，下面是仓库正常 Android JVM 环境中的复现入口。

在正常 Android JVM 环境执行：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.*' \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaiterTest' \
  -x :app:compileFlutterBuildArm64Debug
cd ../..
```

三组当前报告写入仓库根 `app/build/reports/phone-benchmark/`，名称分别是 `core-baseline.tsv`、`core-runtime.tsv`、`plan-runtime.tsv` 及各自 `-events.tsv`。测试先写实际报告，再逐字与六份当前资源比较。额外的 `plan-refusal-single.tsv` / `plan-refusal-run.tsv` 保存两个单动作 run 拒绝对照，不混入 25 场景总计。

CI 调用同一个比较器，生成当前等待策略、请求策略与拒绝对照的差异表，并上传全部 TSV。单独比较请求策略：

```bash
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime.tsv app/build/reports/phone-benchmark/plan-runtime.tsv --format tsv --output app/build/reports/phone-benchmark/plan-comparison.tsv
python3 tooling/phone_compare.py app/build/reports/phone-benchmark/core-runtime-events.tsv app/build/reports/phone-benchmark/plan-runtime-events.tsv --format tsv --output app/build/reports/phone-benchmark/plan-event-comparison.tsv
```

Kotlin main 的 `--runtime` 选择当前单步 runtime 组，`--runtime --plans` 选择批量组；加 `--events` 输出事件表。无参数输出当前 Core 的旧等待适配组。这些命令只输出报告，不改写资源文件或固定提交中的历史 S08 表。
