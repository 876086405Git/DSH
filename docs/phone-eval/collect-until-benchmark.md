# collect.until 与三条请求路线

## 已实测：公开收集结果满足原目标

固定源码 [`3cd14b6e`](https://github.com/ccch1mneyyy/dsh-Go/commit/3cd14b6eb4a609258c487edada99a25795fcc6cb) 的 [Android JVM CI](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46840511689/job/143319731582) 已实际通过。该 job 检出的 `d9d557cc04fbeee7b3eeb5b2fdd3d2c7418ec26d` 与 `3cd14b6e` 源码树相同，包含当时主线 `86285f6a` 和收集正文修复 `d9bf9113`；以下结果绑定这一执行版本。

原收集调用、`max_pages=5`、停止文字 `Page 3 item 4`、15 条 / 3 页及跨页顺序检查均未修改。实际公开 `run` 正文包含全部 15 条和三页摘要，原 `ScriptedPhoneModel.receive` 通过：`public_assertion_failure=null`、`goal_verified=true`，三页首条依次出现；内部收集正文也与同次单步收集正文相同。

| 同目标实际路线 | 请求 | 返回正文 UTF-16 字符 | 假钟 ms | 原公开目标 |
|---|---:|---:|---:|---|
| 原逐步调用 | 2 | 662 | 1325 | 通过 |
| read + collect.until | 1 | 490 | 1125 | 通过 |

这是同一固定合成场景的实际对照，不是从内部 `DONE` 推定完成，也不代表真机时延。原始 `collect-until-attempt.json` 已输出到上述 job 日志并保存在 artifact 中。

## 当前主线整合与历史范围

本分支随后合入主线 [`59fe5353`](https://github.com/ccch1mneyyy/dsh-Go/commit/59fe5353fc62e26bad9133fb8c0555bc67550bc8)，保留其已合入的运行时正文修复及最新改动。**本记录编写时，新 `59fe5353` 整合的 CI 尚未运行（NOT_RUN）**；最新验证状态见该 [PR 的 CI 记录](https://github.com/ccch1mneyyy/dsh-Go/pull/2484/checks)。上面的 `3cd14b6e` 实测不作为 `59fe5353` 整合已运行的证明。原探针、目标和断言保持不变。

下面的旧表、失败回包和 29 项验证只属于 [`988140b2` 冻结版本](https://github.com/ccch1mneyyy/dsh-Go/tree/988140b2726f0c6ebdd0157f1011ee9ac91fb91c)。旧 40 次路线后来暴露了慢导航等待契约缺失，不能继续充当当前运行时的等价完成证据；修正后的固定版本见[合批脚本说明](plan-roundtrips.md)。

## 历史冻结：988140b2

本次把 [运行时收集终止文本](https://github.com/ccch1mneyyy/dsh-Go/pull/2476) 的固定提交 `8893b31944e4e94e761224473c4eec0c26daffff` 与主线 `f1008e2c29dd878a9f77ff3a84799112b2525b29`、[完整屏幕夹具适配](https://github.com/ccch1mneyyy/dsh-Go/commit/db4a7519ac9f490a8ce5a48c6342cad80e799839) 真合后，重新编译并用原 25 场景实际执行逐步、保守 `run`、`read` 也放入 `run` 三条路线。每条路线均保留原动作队列、目标控件、确认/接管和公开结果断言。S10 仍固定在 `8893b319`；下述公开收集正文边界尚未修复。

**三条原脚本路线仍分别为 58、52、40 次请求。** 它们的收集步骤仍单独调用 `collect`。说明文本的更新不会自动改写这个确定性脚本；新增 `collect.until` 的真实合批尝试另列在下文，并按原任务目标判断。

## 同一运行时的 25 场景

每格依次是 **模型请求次数 / 工具返回正文 UTF-16 字符数 / 假钟总毫秒**。这些字符是模型收到的 `ToolOutput.text`，不含发出的计划参数、MCP 包装、图片或 token。假模型每次请求通常推进 200 ms；`slow-navigation` 的末次 500 ms 思考、读屏每次 5 ms、设备动作/等待和人工延迟均保留原输入。这些数不是 Android 真机或真实模型时延。

| 场景 | 逐步 | 保守 run | read 也放入 run |
|---|---:|---:|---:|
| background-collect-one | 2 / 295 / 405 | 2 / 295 / 405 | 2 / 295 / 405 |
| background-read | 1 / 182 / 205 | 1 / 182 / 205 | 1 / 182 / 205 |
| cold-start-popup | 3 / 599 / 2050 | 2 / 380 / 1855 | 2 / 380 / 1855 |
| collect-repeat-stop | 2 / 482 / 2125 | 2 / 482 / 2125 | 2 / 482 / 2125 |
| collect-until | 2 / 662 / 1325 | 2 / 662 / 1325 | 2 / 662 / 1325 |
| continuous-feed | 2 / 385 / 620 | 2 / 385 / 620 | 1 / 187 / 420 |
| draft-save | 3 / 594 / 1045 | 2 / 362 / 850 | 1 / 192 / 645 |
| duplicate-buttons | 2 / 377 / 625 | 2 / 377 / 625 | 1 / 196 / 425 |
| form-submit | 4 / 706 / 1465 | 2 / 359 / 1070 | 1 / 195 / 865 |
| gate-delete-denied | 2 / 191 / 710 | 2 / 191 / 710 | 2 / 191 / 710 |
| gate-send-denied | 2 / 200 / 810 | 2 / 200 / 810 | 2 / 200 / 810 |
| keyboard-obscures | 4 / 744 / 1650 | 4 / 744 / 1650 | 3 / 546 / 1450 |
| login-code-refused-handoff | 3 / 445 / 1315 | 3 / 445 / 1315 | 3 / 445 / 1315 |
| login-wall-handoff | 2 / 407 / 1310 | 2 / 407 / 1310 | 2 / 407 / 1310 |
| mid-task-confirmation | 3 / 457 / 1940 | 2 / 360 / 1745 | 1 / 194 / 1540 |
| paged-list | 4 / 797 / 1465 | 4 / 797 / 1465 | 3 / 599 / 1265 |
| read-order | 1 / 149 / 205 | 1 / 149 / 205 | 1 / 149 / 205 |
| read-shelf | 1 / 182 / 205 | 1 / 182 / 205 | 1 / 182 / 205 |
| search-results | 3 / 596 / 1045 | 2 / 361 / 850 | 1 / 185 / 645 |
| slow-navigation | 3 / 485 / 2930 | 3 / 485 / 2930 | 2 / 285 / 2730 |
| toggle-setting | 2 / 306 / 545 | 2 / 306 / 545 | 1 / 201 / 345 |
| visual-empty-handoff | 2 / 341 / 910 | 2 / 341 / 910 | 2 / 341 / 910 |
| visual-text-fallback | 1 / 281 / 205 | 1 / 281 / 205 | 1 / 281 / 205 |
| web-filter | 2 / 327 / 625 | 2 / 327 / 625 | 1 / 168 / 425 |
| web-page-two | 2 / 295 / 620 | 2 / 295 / 620 | 1 / 185 / 420 |
| **总计** | **58 / 10485 / 26355** | **52 / 9355 / 25180** | **40 / 7330 / 22760** |

三份实际输出分别对应 [逐步资源](https://github.com/ccch1mneyyy/dsh-Go/blob/988140b2726f0c6ebdd0157f1011ee9ac91fb91c/app/android/app/src/test/resources/phone/benchmark-core-runtime.tsv)、[保守计划资源](https://github.com/ccch1mneyyy/dsh-Go/blob/988140b2726f0c6ebdd0157f1011ee9ac91fb91c/app/android/app/src/test/resources/phone/benchmark-plan-runtime.tsv) 和 [read 计划资源](https://github.com/ccch1mneyyy/dsh-Go/blob/988140b2726f0c6ebdd0157f1011ee9ac91fb91c/app/android/app/src/test/resources/phone/benchmark-read-plan-runtime.tsv)。每份含同样的 25 个、按名称排序的场景，以及 14 个非负整数计数列。

同一运行时中，逐步到 read 计划仍减少 18 次假模型请求。总时长差可对账为 `-18 × 200 + 1 × 5 = -3595 ms`：少 18 次普通思考、多 1 次 capture。保守计划到 read 计划为 `-12 × 200 - 4 × 5 = -2420 ms`。这些等式只解释这个固定离散事件模型。

## collect-until：内部完成与公开结果分别核对

原场景先读屏，然后调用 `collect(max_pages=5, until="Page 3 item 4")`。原公开结果要求包含 `收集到 15 条（翻了 3 页`，并按顺序出现 `Page 1 item 1`、`Page 2 item 1`、`Page 3 item 1`。新尝试只把同样已知的输入合为：

```json
{"steps":[{"do":"read"},{"do":"collect","on":{"role":"list"},"max_pages":5,"until":"Page 3 item 4"}]}
```

| 实际路线 | 请求 | 返回字符 | 假钟 ms | 原公开目标 |
|---|---:|---:|---:|---|
| 原逐步 / 保守 run / read 计划（各自） | 2 | 662 | 1325 | 通过 |
| 单独的 read + collect.until 尝试 | 1 | 187 | 1125 | **未通过，不等价** |

新尝试经过真实 `PhoneCore` / 解释器 / `collect`，得到 `DONE` 和两步完成记录；原驱动动作、门禁及接管检查通过，内部收集正文与本次单步收集正文逐字相同。但传给假模型的成功 `run` 正文是 `完成 2 步` 和最后第 3 页屏幕，没有 15 条、3 页的数量摘要，也没有前两页条目。

未修改的 `ScriptedPhoneModel.receive` 在数量摘要检查处实际抛错。因为这会短路后面的顺序检查，JSON 报告另对**同一实际回包**计算 `additional_public_order_check`；前两页条目不在正文中。`goal_verified=false` 同时保留在报告中。内部结果不能替代模型收到的正文，所以 **1 / 187 / 1125 只是未达到同一公开目标的执行量，不计入等价收益或上面的 25 场景合计**。

`until` 是收集终止文本；它与 `wait.until` 条件不同，达到页数上限或读到重复页也可能结束收集。本次原断言和实际正文验证了具体 3 页结果，没有把参数被接受等同于目标完成。

## 与旧冻结表的版本差异

另一次[无 S10 控制](https://github.com/ccch1mneyyy/dsh-Go/commit/db4a7519ac9f490a8ce5a48c6342cad80e799839)在同一 main `f1008e2c` 和相同完整屏幕夹具上实际运行。其三份 25 行 TSV 与本片本轮重新执行的三表逐字相同：在这些固定脚本下，S10 前后所有指标均无变化。这不测量真实模型如何响应新的工具说明或选择合批。

旧 [read 计划比较](https://github.com/ccch1mneyyy/dsh-Go/blob/defe96c9c78e0fb3158428c72a2988a6e0844bc1/docs/phone-eval/plan-roundtrips.md) 的固定结果来自 `defe96c9c78e0fb3158428c72a2988a6e0844bc1`：三路字符总计为 10917 / 9661 / 7358。首轮 S25 的 [b1aeb2d7 冻结表](https://github.com/ccch1mneyyy/dsh-Go/tree/b1aeb2d7fc294538022bd8507c2e1bde429c799a/app/android/app/src/test/resources/phone)在 main `c22bf75c` 上得到 10485 / 9277 / 7070，分别少 432 / 384 / 288；当时逐场景的其他计数列均相同。`collect-until` 的原三路线从各 678 字变为各 662 字，请求和时长没有变化。

首轮运行继承了主线 [屏幕头格式调整](https://github.com/ccch1mneyyy/dsh-Go/commit/0197ea1b468f178b8ce449d068aead3f1cc33ed5)：四个 ` · ` 分隔符变为 `·`，每个完整屏幕头少 8 个 UTF-16 字符。这与首轮总差相容；当时未保存逐回包屏幕头次数，未做逐回包归因。

本轮继承主线的 `RuntimeWait.fullResultScreen`，共享假驱动按真实驱动契约在该标志下返回完整屏幕。相对 b1 冻结表，逐步字符不变，保守计划增加 78，read 计划增加 260；变化分别落在 `mid-task-confirmation`（两条计划路线各 +78）、`toggle-setting`（read 计划 +104）、`web-page-two`（read 计划 +78）。逐场景的其他 13 个计数列均不变。这是当前主线与夹具版本的对照，不能把字符变化记作 S10 的新增收益。

旧提交和旧表保留。首轮原 27 项回归仅因旧 read 计划字符基线失败的记录也保留。本轮直接继承 S23 按实际输出更新的保守计划和 read 计划资源，没有再手改表值；完整重新编译和三路线执行验证了它们。

## 复现与覆盖边界

从仓库根目录，在正常 Android JVM 构建环境执行：

```bash
cd app/android
gradle :app:testArm64DebugUnitTest \
  --tests 'io.github.ccch1mneyyy.dsh_app.phone.benchmark.*' \
  -x :app:compileFlutterBuildArm64Debug
cd ../..
```

报告写入仓库根 `app/build/reports/phone-benchmark/`：三路线为 `core-runtime.tsv`、`plan-runtime.tsv`、`read-plan-runtime.tsv`；额外尝试为 `collect-until-attempt.json`。现有 JVM CI 自动发现新测试，并上传三份 TSV 和该 JSON。当前测试要求实际公开回包满足原数量和顺序检查，且 `goal_verified=true`；`3cd14b6e` 已实际通过；本记录编写时，新 `59fe5353` 整合的 CI 尚未运行（NOT_RUN），最新验证状态见该 [PR 的 CI 记录](https://github.com/ccch1mneyyy/dsh-Go/pull/2484/checks)。旧冻结版本中预期失败的测试与 `goal_verified=false` 报告不作为当前通过结果。CI 会把这份 JSON 原样写入日志，并保留 artifact。

在已编译的测试 classpath 上，`PhoneDeviceBenchmarksKt --runtime`、`--runtime --plans`、`--runtime --read-plans` 输出三表；`PhoneCollectUntilBenchmarkTestKt` 输出额外尝试 JSON。额外入口退出码表示执行是否完成，任务是否等价请读 `goal_verified`。

988140b2 历史版本的本地验证使用 Kotlin 2.2.20 / JDK 21 的纯 JVM 子集：本次把 41 个生产源、11 个测试/夹具源及 2 个明确的 Android-free 支持源一同鲜编为新的 jar，没有加载旧生产 jar。最终 29 项行为/基线检查通过，三路各 25 个实际场景及单独尝试均有命令与原始输出。没有执行完整 Android/Flutter 构建或真机测量，场景的驱动和时钟仍为合成输入。
