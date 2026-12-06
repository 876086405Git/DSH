# read-plan 与技能脚本回放

[English](skill-replay.en.md) · [模型延时对照](model-delay.md)

这项基准在原有逐步、run、read-plan、task 四条路线之外，增加先学习一次、再用
`run {skill, params}` 执行同一任务的 replay 路线。固定沿用延时实验的24题，只有
预先排除的 `login-code-refused-handoff` 不在集合内。编不出脚本、回放偏离或目标
未完成的题仍保留，不按运行结果筛成一个全成功题集。

## 两遍如何执行

第一遍把每次主请求的思考时间统一设为2000 ms，再使用现有
`PhonePlanRequests.batch(..., BenchmarkPlanStrategy.READS_AND_ACTIONS)` 分组。每条请求经过生产 Core、原生解释器、
原门禁和同一脚本设备。原有响应检查、迁移顺序和最终目标继续执行。

实际 RUN 的 plan、result 和 trace 游标进入 `PhoneSkillRuns`；任务收尾后，先检查
生产流程要求的 `planCoverageComplete`，再调用 `PhoneSkillScriptCompiler.compilePrepared`。
RUN 外的动作不能被几个成功片段掩盖；拒绝原因保留在报告中。编译参数按实际训练
输入与最终脚本的参数引用对应，不从未来屏幕、目标答案或旧元素编号制造脚本。

第二遍新建设备、任务、时钟和门禁状态。只把编译出的脚本及参数带过去，经过真实
`PhoneSkillStore.putDraft/accept` 保存，再调用生产 `run {skill,params}`。技能说明
元数据与接受操作是合成测试前置；这不代表自然语言提案、用户接受界面或完整自动
学习过程已经测过。应用版本和签名在该夹具中未知，不声称覆盖版本变更校验。

动作覆盖、编译成功、脚本完成与原目标通过分别记录。中间读屏不一定增加动作
trace，因此不能只凭覆盖完整或最后一屏宣称所有原检查点均已通过。

偏离位置取首次回放的原生 `stopped_at`，保留首次 outcome。该位置不证明失败动作
尚未发生；测试控制器不能据此重发结果不明的写操作。实际交回后的主模型请求另计，
恢复成功也不改写首次回放的失败记录。未能证明原目标完成的行保持失败。
当前恢复控制器至多执行一次公开 `screen`，不重试写操作；结果只覆盖这项只读恢复策略。

## 计数和时间

这里只执行 B 组：主模型2000 ms、快模型设置500 ms，不运行57点矩阵。read-plan
和 replay 都走主模型与原生工具；没有调用快档的路径记录实际零次，不能把500 ms
配置值当作已经发生过一次快档请求。

| 指标 | 口径 |
|---|---|
| 主模型请求 | 实际执行的脚本请求，包括必要的准备、核验及交回后请求；非真实provider POST |
| 下发字符 | 实际返回给模型的工具正文UTF-16长度；不含未发送的内部步骤、技能文件、网络包装或token |
| 总时长 | 该遍设备夹具逻辑钟的实际推进 |
| 六段时间 | 主模型、快模型、读屏、派发、设备等待、人工等待；另列未分配，并核对总和 |
| 回放成功 | 首次脚本及相应原目标检查的结果；与恢复后最终目标分开 |
| 恢复请求 | 首次回放未通过原目标检查后实际新增的主模型请求；未执行或未知保留空值 |

训练成本与第二遍成本分别展示。编译与保存脚本的宿主耗时未测，不进入六段逻辑账，
也不将其写成零。这里不报告真实设备延迟、模型网络耗时、token收益或摊销次数。
宿主CPU与文件IO（包括回放时查询和读取脚本）均不推进这只逻辑钟。
提前中止的训练只在原始记录中保留已执行前缀，完整计数和时间为空。失败回放行若有
已知时长，它表示失败尝试及已经发生的恢复成本，不表示完成整题的耗时。

## 执行入口

在独立 [Phone delay benchmark 工作流](../../.github/workflows/phone-delay-benchmark.yml)
选择 `measurement=replay` 和需要测试的 ref。它先取得真实 Gradle Test classpath，
再只运行这项 B 组对照，不编译 Dart worker，不执行旧矩阵。普通 `ci.yml` 没有增加
这项测量；新的 Kotlin main 位于测试源中，正常编译不会自动执行它。

本地先从干净的相关源码导出本次 Gradle runtime JSON，再从同一 checkout 执行：

```sh
(
  cd app/android
  gradle --no-configuration-cache \
    -I ../../tooling/phone_task_benchmark/ci-runtime.init.gradle \
    -PphoneBenchmarkRuntimeFile=/path/to/gradle-runtime.json \
    :app:testArm64DebugUnitTest -x :app:compileFlutterBuildArm64Debug
)
python3 tooling/phone_task_benchmark/replay.py \
  --native-classpath /path/to/gradle-runtime.json \
  --out /path/to/new-replay-results
```

导出器在项目编译前和 Test 导出时分别读取 Git 状态；回放再次检查当前状态。
`app/android`、`tooling/phone_task_benchmark`、`app/pubspec.yaml` 与 `app/pubspec.lock`
范围内的已暂存、未暂存和未忽略的未跟踪修改均会阻断运行，三个时点的 source head/tree
须一致。无关文档和已忽略的构建产物不阻断。缺少双时点 `source_guard` 的旧元数据必须
重新导出，不能仅恢复干净源码后复用。每次受管构建先清除旧元数据；此入口不支持
Gradle configuration cache，普通编译缓存保留。构建与回放期间不要修改源码或 classpath；
这些检查记录源码状态，不是全部 class 字节、外部依赖或并发写入的证明。

运行器不提供手工挑选生产类的 standalone 回退。Kotlin 报告明确以 UTF-8 字节输出，
避免标准输出 locale 将中文替换为问号。输出包括原始训练／编译／回放记录、逐题 `cases.tsv`、中文
`summary.md`、来源与命令回执。全部24行保留；另列明确名单的可编译子集，该子集的
失败回放也不删除。只有同一子集两边全部目标通过且时间完整，才给出总时长差。

## 实际结果：S27与S32，B组

S27的[实际运行46934762543](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46934762543)中，固定24题的read-plan训练全部通过；9题生成脚本，
其中1题首次回放通过原目标，另外8题各执行一次公开读屏后最终通过。15题未执行回放，
保留拒绝原因与空指标。同一9题子集的回放增加8次主请求、1412个正文字符和13390 ms，
本次测量没有显示该子集整体提速。

测量源码为 `13b88e263015d07680d4d3d4c5759c7851f5f4a7`，tree为 `f3fcf4c97f8dead04ddaa0b87f5a0a70b66d554b`。job `143653252139`
实际完成Kotlin测试源编译、Gradle JVM测试和replay入口；Java使用本次Gradle导出的298项
Test classpath，命令退出0。这里只执行B组，未运行57点矩阵。

artifact `15637530335`（`phone-task-benchmark`）为76756字节、16个文件，ZIP SHA256：
`7a6ecf5a1dc2b5d0c593e324e35b08bf0e605d551847721a274ce19e49228167`。
原始 `native-result.json` SHA256为
`4a0fefdd8aeb103bec76899a280f9799aa8f55e550ad9a0a37d67ac52c1a54d6`。
结果绑定这一源码和运行；后续主线或仅更新文档的提交不构成另一次测量。

S32的[实际运行46988092909](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46988092909)
完成于2026-12-03（UTC+8）。同一24题训练全部通过，同一9题生成脚本；9题首次回放
均通过原目标，没有恢复请求。另15题仍在覆盖前置检查中拒绝，回放指标仍为空。
相比S27的同9题回放，主请求减少8次、正文减少1412个UTF-16字符、逻辑时间减少15080 ms；
相比本轮同9题read-plan，主请求和正文字符数相同，逻辑时间减少1690 ms。

S32测量源码为 `44c82bb7062bf7b544c671de2e5c2d92b4039835`，tree为
`5ee7a354ba287011dfe5a5552500738444a4732e`。产物中的CI来源、replay来源和本次Gradle
runtime均指向这一head/tree；构建前与导出时的 `source_guard` 均记录干净的受管源码。
使用298项Test classpath，replay命令退出0。artifact `15663672735`
（`phone-task-benchmark`）为76483字节，ZIP SHA256为
`afaa357ebba173d708d9420bd4a899bdb8d6b1d7c8f75d0d4238483c52c767c6`；
原始 `native-result.json` SHA256为
`f300074bb2135cbc3351b8260bb8253b5197e4d6690ec954caf66a2669d3db87`。
以下“S32之后”只归属于这次冻结测量；随后合入main的分支头及后续修订未在此表重测。

### 同一集合的比较

| 范围／指标 | S27 | S32之后 |
| --- | ---: | ---: |
| 固定题数／生成脚本数 | 24／9 | 24／9 |
| 同9题首次原目标通过 | 1／9 | 9／9 |
| 同9题最终原目标通过，含恢复 | 9／9 | 9／9 |
| 同9题恢复主请求 | 8 | 0 |
| 全24题read-plan主请求 | 38 | 38 |
| 全24题read-plan正文UTF-16字符 | 7479 | 7476 |
| 全24题read-plan逻辑ms | 89745 | 89745 |
| 同9题read-plan主请求 | 9 | 9 |
| 同9题read-plan正文UTF-16字符 | 1789 | 1789 |
| 同9题read-plan逻辑ms | 21930 | 21930 |
| 同9题replay主请求，含恢复 | 17 | 9 |
| 同9题replay正文UTF-16字符，含恢复 | 3201 | 1789 |
| 同9题replay逻辑ms，含恢复 | 35320 | 20240 |

9题名单为：continuous-feed, draft-save, duplicate-buttons, form-submit, mid-task-confirmation, search-results, toggle-setting, web-filter, web-page-two。
两次子集名单相同，均按实际生成脚本确定；S27的8个首次未达标回放全部保留。
这9题的训练记录逐字段相同。全24题训练并非全部相同：keyboard-obscures第三次调用的
正文和原生屏幕少了空的“中部”标题及换行，579→576字符，其他训练字段相同。
这3个字符不计作回放收益。全24题的replay总量未知，不能把9题回放与24题训练直接相减。

| 同9题／ms | 主模型 | 快模型 | 读屏 | 派发 | 设备等待 | 人工等待 | 未分配 | 合计 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| read-plan | 18000 | 0 | 390 | 280 | 2560 | 700 | 0 | 21930 |
| S27 replay | 34000 | 0 | 340 | 280 | 0 | 700 | 0 | 35320 |
| S32之后 replay | 18000 | 0 | 360 | 280 | 900 | 700 | 0 | 20240 |
| S27 replay − read-plan | 16000 | 0 | -50 | 0 | -2560 | 0 | 0 | 13390 |
| S32 replay − read-plan | 0 | 0 | -30 | 0 | -1660 | 0 | 0 | -1690 |
| S32 replay − S27 replay | -16000 | 0 | 20 | 0 | 900 | 0 | 0 | -15080 |

账本精确闭合：S27为 `35320 − 21930 = 16000 − 50 − 2560 = 13390 ms`；
S32为 `20240 − 21930 = -30 − 1660 = -1690 ms`。两轮回放之差为
`20240 − 35320 = -16000 + 20 + 900 = -15080 ms`。
S27的8次恢复请求各新增2000 ms主模型时间。S27设备等待账归零只说明未追加独立等待段；
设备事件仍会在模型时间推进中交付，不能把这项零值解释为设备状态即时完成。

### 第一遍：24题read-plan训练

以下保留S27的24题训练明细；S32只有上文说明的keyboard-obscures字符数改为576，
其余训练字段相同。两轮24题均通过原目标检查；快请求、快观测字符与快模型时间均为实际零。

| 场景 | 脚本 | 主请求 | 正文UTF-16字符 | 逻辑ms |
| --- | --- | --- | --- | --- |
| background-collect-one | 覆盖未通过 | 2 | 323 | 4005 |
| background-read | 覆盖未通过 | 1 | 205 | 2005 |
| cold-start-popup | 覆盖未通过 | 2 | 398 | 5455 |
| collect-repeat-stop | 覆盖未通过 | 2 | 510 | 5725 |
| collect-until | 覆盖未通过 | 2 | 690 | 4925 |
| continuous-feed | 已编译 | 1 | 201 | 2220 |
| draft-save | 已编译 | 1 | 201 | 2445 |
| duplicate-buttons | 已编译 | 1 | 205 | 2225 |
| form-submit | 已编译 | 1 | 204 | 2665 |
| gate-delete-denied | 覆盖未通过 | 2 | 200 | 4310 |
| gate-send-denied | 覆盖未通过 | 2 | 209 | 4410 |
| keyboard-obscures | 覆盖未通过 | 3 | 579 | 6850 |
| login-wall-handoff | 覆盖未通过 | 2 | 425 | 4910 |
| mid-task-confirmation | 已编译 | 1 | 203 | 3340 |
| paged-list | 覆盖未通过 | 3 | 641 | 6665 |
| read-order | 覆盖未通过 | 1 | 158 | 2005 |
| read-shelf | 覆盖未通过 | 1 | 191 | 2005 |
| search-results | 已编译 | 1 | 194 | 2445 |
| slow-navigation | 覆盖未通过 | 3 | 512 | 8030 |
| toggle-setting | 已编译 | 1 | 210 | 2145 |
| visual-empty-handoff | 覆盖未通过 | 2 | 359 | 4510 |
| visual-text-fallback | 覆盖未通过 | 1 | 290 | 2005 |
| web-filter | 已编译 | 1 | 177 | 2225 |
| web-page-two | 已编译 | 1 | 194 | 2220 |

### 第二遍：S27技能回放与实际恢复

逻辑ms和字符包含该题已经发生的恢复；首次与最终目标分开。9次原生结果均为DONE，
`stopped_at`均为null，没有可填写的原生停止步。表中“—”保留未执行或未报告，
不是第0步或零成本。未执行的15题在表中保留。

| 场景 | 主请求 | 正文UTF-16字符 | 逻辑ms | 首次目标 | 最终目标 | 原生偏离步 | 恢复请求 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| background-collect-one | — | — | — | 未执行 | — | — | — |
| background-read | — | — | — | 未执行 | — | — | — |
| cold-start-popup | — | — | — | 未执行 | — | — | — |
| collect-repeat-stop | — | — | — | 未执行 | — | — | — |
| collect-until | — | — | — | 未执行 | — | — | — |
| continuous-feed | 2 | 394 | 4050 | 未通过 | 通过 | — | 1 |
| draft-save | 2 | 380 | 4085 | 未通过 | 通过 | — | 1 |
| duplicate-buttons | 2 | 379 | 4050 | 未通过 | 通过 | — | 1 |
| form-submit | 2 | 377 | 4120 | 未通过 | 通过 | — | 1 |
| gate-delete-denied | — | — | — | 未执行 | — | — | — |
| gate-send-denied | — | — | — | 未执行 | — | — | — |
| keyboard-obscures | — | — | — | 未执行 | — | — | — |
| login-wall-handoff | — | — | — | 未执行 | — | — | — |
| mid-task-confirmation | 2 | 378 | 4785 | 未通过 | 通过 | — | 1 |
| paged-list | — | — | — | 未执行 | — | — | — |
| read-order | — | — | — | 未执行 | — | — | — |
| read-shelf | — | — | — | 未执行 | — | — | — |
| search-results | 2 | 379 | 4085 | 未通过 | 通过 | — | 1 |
| slow-navigation | — | — | — | 未执行 | — | — | — |
| toggle-setting | 1 | 210 | 2045 | 通过 | 通过 | — | 0 |
| visual-empty-handoff | — | — | — | 未执行 | — | — | — |
| visual-text-fallback | — | — | — | 未执行 | — | — | — |
| web-filter | 2 | 329 | 4050 | 未通过 | 通过 | — | 1 |
| web-page-two | 2 | 375 | 4050 | 未通过 | 通过 | — | 1 |

### S27为什么8题需要再读一次屏幕

原始9份编译脚本的23个步骤均只有 `expect.app=org.dsh.benchmark.fixture`。
[编译器](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillScriptCompiler.kt)在缺少更具体已观察条件时可以回退到应用条件；
[真实等待器](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/runtime/RuntimeWaiter.kt)在捕获满足该条件后即可返回。
本次每一步实际记录 `waited_for=expect`、`wait_ms=5`；这5 ms是捕获成本，
不能证明原题要求的文字或页面已经出现。

8个首次未达标回包仍是旧页面，目标在公开正文和 `native_result.screen` 中都缺失。
公开正文完整包含该原生屏幕，证据指向观察时点尚早。原动作、顺序、输入和门禁检查仍通过；
失败项是原最终响应的目标检查，没有记录原生定位失败、超时或中止步骤。
[CLI](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/PhoneReplayBenchmark.kt)保留这次失败，另发一条真实 `screen`，不重发写操作。

例如continuous-feed的训练为1次请求、2220 ms；第二遍首个run在2045 ms返回Page 1，
原目标是Page 2 item 5。恢复请求的模型区间为2045→4045 ms，实际读屏在4050 ms返回Page 2。
[脚本设备](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/ScriptedPhoneDriver.kt)将帧变化排入事件队列，
[逻辑钟](https://github.com/ccch1mneyyy/dsh-Go/blob/13b88e263015d07680d4d3d4c5759c7851f5f4a7/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/BenchmarkClock.kt)在模型时间推进时执行到期事件。
因此设备变化可以与模型阶段重叠，额外主请求仍完整计数，并计入2000 ms模型逻辑时间。
唯一首次通过的toggle-setting原夹具设置 `readyMs=0`，首次回包已经显示开关开启。

以上保留S27当时的机制证据；S27尚未包含具体后置条件改动。S32的独立测量如下，
结论仍限于本批固定合成轨迹。

### 第二遍：S32之后的首次回放

以下9题首次及最终目标均通过，原生outcome均为DONE、`stopped_at`均为null，
恢复请求均为0。S27中另外8题失败的是最终回包检查，不能将其写成8次原生运行时偏离。
未生成脚本的15题名单、覆盖拒因与未执行空值和S27相同，未从固定集合移除。

| 场景 | 主请求 | 正文UTF-16字符 | 逻辑ms | 读屏ms | 派发ms | 设备等待ms | 人工等待ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| continuous-feed | 1 | 201 | 2125 | 30 | 20 | 75 | 0 |
| draft-save | 1 | 201 | 2240 | 50 | 40 | 150 | 0 |
| duplicate-buttons | 1 | 205 | 2125 | 30 | 20 | 75 | 0 |
| form-submit | 1 | 204 | 2355 | 70 | 60 | 225 | 0 |
| mid-task-confirmation | 1 | 203 | 2860 | 45 | 40 | 75 | 700 |
| search-results | 1 | 194 | 2240 | 50 | 40 | 150 | 0 |
| toggle-setting | 1 | 210 | 2045 | 25 | 20 | 0 | 0 |
| web-filter | 1 | 177 | 2125 | 30 | 20 | 75 | 0 |
| web-page-two | 1 | 194 | 2125 | 30 | 20 | 75 | 0 |

每题主模型时间2000 ms，快模型与未分配均为0，和表内四个设备／人工阶段相加等于逻辑时长。
S32产物的23步脚本包含17个 `exists`、3个参数化 `text_equals`、2个 `changed`
和1个应用兜底条件。continuous-feed的滚动等待实测为85 ms，首次2125 ms回包已含
Page 2 item 5；S27同一步仅等5 ms便返回Page 1，之后另读一次屏幕才通过。

源码接缝位于[成功步观察](https://github.com/ccch1mneyyy/dsh-Go/blob/44c82bb7062bf7b544c671de2e5c2d92b4039835/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/runtime/PhoneInterpreter.kt)、
[后置事实提取](https://github.com/ccch1mneyyy/dsh-Go/blob/44c82bb7062bf7b544c671de2e5c2d92b4039835/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillPostconditions.kt)
和[脚本编译](https://github.com/ccch1mneyyy/dsh-Go/blob/44c82bb7062bf7b544c671de2e5c2d92b4039835/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillScriptCompiler.kt)：
解释器从已取得的派发前帧与成功后的实际帧记录候选事实，Core保留任务归属与来源检查，
编译器保留显式expect并投影可保存的观察条件。等待仍由原有运行时执行；观察事实不进入公开回包。
[测量驱动](https://github.com/ccch1mneyyy/dsh-Go/blob/44c82bb7062bf7b544c671de2e5c2d92b4039835/app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/ScriptedPhoneDriver.kt)
转发已有派发帧，使真实Core链路能取得该事实；计数、目标断言和至多一次公开读屏的恢复策略保持原口径。
本次观察只支持上述固定轨迹及训练实参的结果，不证明所有新参数、后台应用或其他帧结构均可泛化。

### 15题未生成脚本的实际原因

15题全部在 `planCoverageComplete` 前置检查中返回 `PLAN_COVERAGE_INCOMPLETE`，
未进入 `compilePrepared`；不能称为15个已经执行编译器后得到的内部拒因。
按实际训练调用与原始details分为以下5个互斥组，共15题；未截取成功片段替代整题。

| 分组原因 | 题数 | 原始details特征 | 场景 |
| --- | ---: | --- | --- |
| 只有screen读取，没有RUN记录 | 4 | runs=0; actions=0; gap=null; confirmationUnresolved=false | background-read, read-order, read-shelf, visual-text-fallback |
| collect或handoff产生当前记录不支持的效果缺口 | 5 | runs=0; actions=0; gap=UNSUPPORTED_EFFECT | background-collect-one, collect-repeat-stop, collect-until, login-wall-handoff, visual-empty-handoff |
| 已有RUN片段，但RUN外仍有动作，未覆盖整题 | 3 | runs=1; actions=3; gap=null | cold-start-popup, keyboard-obscures, paged-list |
| 拒绝确认后没有完整可回放计划 | 2 | runs=0; actions=0; gap=null; confirmationUnresolved=true | gate-delete-denied, gate-send-denied |
| 有独立动作和读屏，但没有RUN记录 | 1 | runs=0; actions=1; gap=null | slow-navigation |
| **合计** | **15** | **4 + 5 + 3 + 2 + 1 = 15** | **固定24题中未生成脚本的全部题，无重复、无遗漏** |

5题效果缺口中，实际调用为3题collect、2题handoff；3题片段覆盖不足分别仍有RUN外的
open、key/tap或scroll。actions是整份任务记录的动作计数，不是单个RUN的步骤数。
拒绝确认的2题均按预期拒绝并通过原目标；不能靠回放被拒绝的写操作提高编译率。
第一组明确要求confirmationUnresolved=false，
因此不与拒绝确认组重叠。以上是本次记录未满足覆盖前提的分组，不是对未来学习能力的预测。

这15题记录中的 `tap_xy` 和 `userIntervened` 均为false，未按题名改写标志。
这些结果说明本次整任务覆盖条件未满足，不表示已经穷尽所有学习方式或编译拒绝条件。

RUN中的Read、Wait和Collect已有
[编译支持](https://github.com/ccch1mneyyy/dsh-Go/blob/cf7ba5ca60abaa0b551cb9a7c0d00c50c28afb4d/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneSkillScriptCompiler.kt)。
独立screen、collect或handoff调用仍不构成覆盖整题的RUN记录，不能据本表判断这些RUN动作尚未实现。

4个纯读屏场景没有物理动作，不满足现行
[起草与学习资格](https://github.com/ccch1mneyyy/dsh-Go/blob/cf7ba5ca60abaa0b551cb9a7c0d00c50c28afb4d/app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/skills/PhoneTaskTrace.kt)；
3个片段场景仍含RUN外的真实动作。改写调用轨迹需要另行验证完整效果与学习条件，
不能仅放宽编译器或丢掉未被计划记录覆盖的动作。

保留原调用轨迹、学习资格和成功判定时，现有记录尚未证明可仅通过放宽编译器而安全新增的类别。
未执行的replay仍保留为“未执行”，不计作零耗时或成功回放。

### S27每题六段账

单位为ms；最后一列为未分配。每个已执行行的七项之和等于该遍实际逻辑时长。

| 场景／路线 | 主模型 | 快模型 | 读屏 | 派发 | 设备等待 | 人工等待 | 未分配 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| background-collect-one/read_plan | 4000 | 0 | 5 | 0 | 0 | 0 | 0 |
| background-collect-one/replay | — | — | — | — | — | — | — |
| background-read/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| background-read/replay | — | — | — | — | — | — | — |
| cold-start-popup/read_plan | 4000 | 0 | 75 | 60 | 1320 | 0 | 0 |
| cold-start-popup/replay | — | — | — | — | — | — | — |
| collect-repeat-stop/read_plan | 4000 | 0 | 45 | 40 | 1640 | 0 | 0 |
| collect-repeat-stop/replay | — | — | — | — | — | — | — |
| collect-until/read_plan | 4000 | 0 | 45 | 40 | 840 | 0 | 0 |
| collect-until/replay | — | — | — | — | — | — | — |
| continuous-feed/read_plan | 2000 | 0 | 30 | 20 | 170 | 0 | 0 |
| continuous-feed/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| draft-save/read_plan | 2000 | 0 | 55 | 40 | 350 | 0 | 0 |
| draft-save/replay | 4000 | 0 | 45 | 40 | 0 | 0 | 0 |
| duplicate-buttons/read_plan | 2000 | 0 | 30 | 20 | 175 | 0 | 0 |
| duplicate-buttons/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| form-submit/read_plan | 2000 | 0 | 80 | 60 | 525 | 0 | 0 |
| form-submit/replay | 4000 | 0 | 60 | 60 | 0 | 0 | 0 |
| gate-delete-denied/read_plan | 4000 | 0 | 10 | 0 | 0 | 300 | 0 |
| gate-delete-denied/replay | — | — | — | — | — | — | — |
| gate-send-denied/read_plan | 4000 | 0 | 10 | 0 | 0 | 400 | 0 |
| gate-send-denied/replay | — | — | — | — | — | — | — |
| keyboard-obscures/read_plan | 6000 | 0 | 70 | 60 | 720 | 0 | 0 |
| keyboard-obscures/replay | — | — | — | — | — | — | — |
| login-wall-handoff/read_plan | 4000 | 0 | 10 | 0 | 0 | 900 | 0 |
| login-wall-handoff/replay | — | — | — | — | — | — | — |
| mid-task-confirmation/read_plan | 2000 | 0 | 55 | 40 | 545 | 700 | 0 |
| mid-task-confirmation/replay | 4000 | 0 | 45 | 40 | 0 | 700 | 0 |
| paged-list/read_plan | 6000 | 0 | 80 | 60 | 525 | 0 | 0 |
| paged-list/replay | — | — | — | — | — | — | — |
| read-order/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| read-order/replay | — | — | — | — | — | — | — |
| read-shelf/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| read-shelf/replay | — | — | — | — | — | — | — |
| search-results/read_plan | 2000 | 0 | 55 | 40 | 350 | 0 | 0 |
| search-results/replay | 4000 | 0 | 45 | 40 | 0 | 0 | 0 |
| slow-navigation/read_plan | 6000 | 0 | 40 | 20 | 1970 | 0 | 0 |
| slow-navigation/replay | — | — | — | — | — | — | — |
| toggle-setting/read_plan | 2000 | 0 | 25 | 20 | 100 | 0 | 0 |
| toggle-setting/replay | 2000 | 0 | 25 | 20 | 0 | 0 | 0 |
| visual-empty-handoff/read_plan | 4000 | 0 | 10 | 0 | 0 | 500 | 0 |
| visual-empty-handoff/replay | — | — | — | — | — | — | — |
| visual-text-fallback/read_plan | 2000 | 0 | 5 | 0 | 0 | 0 | 0 |
| visual-text-fallback/replay | — | — | — | — | — | — | — |
| web-filter/read_plan | 2000 | 0 | 30 | 20 | 175 | 0 | 0 |
| web-filter/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |
| web-page-two/read_plan | 2000 | 0 | 30 | 20 | 170 | 0 | 0 |
| web-page-two/replay | 4000 | 0 | 30 | 20 | 0 | 0 | 0 |

### 复算与边界

S27原始55条调用、S32原始47条调用，各对应24份训练与9份回放指标。从调用序号、实际正文UTF-16长度和
请求前／派发／返回端点分别复算，与各自33份指标、逐题表及汇总一致。内部六段分类来自
`BenchmarkClock`的实际标签输出，已核守恒与汇总；原始产物没有另存一份独立逐事件分类流。

S27工作流作业实际395秒，Gradle步骤285秒；这些宿主时间与上述逻辑毫秒分开。
真实设备、provider和Flutter codec仍未执行；编译、接受、文件IO及脚本查询CPU耗时
仍未测，不写成零。训练成本未混入第二遍，也未声称得到了摊销阈值、token收益或真实网络延迟。
