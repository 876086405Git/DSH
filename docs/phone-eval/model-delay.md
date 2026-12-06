# 模型延时参数的路线对比

[English](model-delay.en.md) · [task 基准](task-benchmark.md)

本实验固定原有 24 个共同目标场景，分别执行逐步调用、保守 run 和 task 起步路线。
原有验证码场景 login-code-refused-handoff 只在 legacy 的 25 场景控制中保留；
它不会随参数变化加入或移出比较集合。新的失败、未知和未完成都保留在该参数点，
不能筛掉后再宣称整组提速。

加上 `--include-read-plans` 会实际追加 `read_plan` 基线；不加时仍执行原三路线。
原 run 由 `PhoneDelayBenchmark run` 使用 `ACTIONS_ONLY` 生成，read_plan 则使用同一 producer 的
`READS_AND_ACTIONS`，即已有 [read-plan 分组策略](plan-roundtrips.md)。它们是不同 profile；
读屏合批的历史 25 题请求数不能替代本矩阵的 24 题保守基线，也不能据此换算新延时。
新增路线先按原顺序映射 thinkMs，再分组和执行；原过渡响应、中途核对、门禁及最终目标不变。

## 输入与时间口径

| 组 | 每次主侧请求 M | 每次快档请求 F |
|---|---:|---:|
| A | 200 ms | 200 ms |
| B | 2,000 ms | 500 ms |
| C | 5,000 ms | 800 ms |
| D | 8,000 ms | 1,200 ms |

这四组是统一覆盖规则：每条基线路线的每次脚本工具请求使用 M；task 路线的每次 MCP 请求，
包括后台预读、handoff、再次 task 和恢复读取，也使用 M。每次真实 localhost HTTP 请求使用 F。原慢导航主侧读取的 500 ms 和
第 2 个快请求的 500 ms 也被替换。legacy 单独重新执行，保留这两条旧规则；
因此 A 与 legacy 是两个不同实验，不能把旧数字换成 A 标签。

只改变模型延时输入。设备、动作、确认决定、人工等待、停止条件、原目标与返回断言不变。
异步设备可以在思考期间继续推进，所以读取次数、等待量、返回结果和路径都可能变化。
所有这些变化按真实运行记录，不能由旧请求数乘新延时推算。

每例记录六项互斥时间：主侧思考、快档思考、设备捕获、动作派发、设备等待、确认/人工等待；
漏标时间另列未分配。账本取实际逻辑钟推进，和总时间核对。模型推进与原生执行发生
无法完整计时的重叠时，elapsed 保持未知。真实 Dart Timer/Stopwatch 仍作为生产
宿主期限和回执时间来源；它们不是六项夹具时间。真机、真实 provider 和 Flutter codec
仍不在本实验范围。

## 哪些期限随参数推进

逻辑 advance 直接推进 BenchmarkClock。Fixture 的 PhoneEnv.nowMs、PhoneTasks、
SerialWorker、PhoneTaskSessions 和原生 PhoneOperatorBridge 都接入该钟；
RuntimeWaiter 的读屏等待、解释器 remaining 和原生准入剩余期限因此读取新时间。

task 路线的主侧 M 在解析 MCP 后、当前调用的 Sessions/Bridge admit 前推进，当前调用的
640,000 ms 总期限从随后准入起算。快侧 F 在已启动 task 内推进，会影响其原生
remaining、子调用准入和最终 PhoneCallWork.run 提交时的期限检查。新参数仍可能改变
设备事件何时已发生、原观察是否成立及路径是否完成，不能假定只增加一项常数。

以下部分仍按真实墙钟运行：

| 部分 | 本实验保留的实际行为 |
|---|---|
| Dart Bridge | requestLog.now 来自 Stopwatch，入口 Timer 和配置阶段剩余时间按墙钟 |
| Dart operator loop | Bridge 未传虚拟 now，使用默认 Stopwatch 和真实 Timer |
| HTTP/SSE | 发送响应头的 Future.timeout 为 30 秒，SSE 空闲超时默认 45 秒 |
| JVM 协调 | SerialWorker 预算值读逻辑钟，但 Future.get 的 50 ms 轮询和 monitor wait 仍是实际线程等待 |
| 外层传输 | peer 直接调用 PhoneCallWork.run；Android 宿主的 schedule 定时递送与真实引擎 socket 未执行 |

夹具收到 HTTP 请求后立即通过 RPC 推进逻辑 F，不实际休眠 F 毫秒。
因此大 F 的逻辑总时间不是 provider 响应延时、网络超时或完整端到端 task deadline 的等价模拟。
这里得到的平衡区间只属于上述设备事件、模型输入和混合时钟契约；真实线程/进程故障也会
作为执行错误保留。控制器的四次慢导航恢复上限保持不变，不为统一 A 自动恢复旧 500 ms。

## 执行

普通 PR 的 Android JVM 作业使用原 Gradle 命令，不加载本实验的 init 脚本、不生成运行类路径文件，也不运行延时矩阵。
57 点复测位于独立的 [Phone delay benchmark 工作流](../../.github/workflows/phone-delay-benchmark.yml)，
仅通过 `workflow_dispatch` 手动触发，选择 `measurement=delay-matrix`；全量 Git 历史和运行类路径导出只用于该工作流。
默认的 `measurement=replay` 单独执行[技能回放 B 组对照](skill-replay.md)，不重复这57点。
手动运行绑定所选 ref 的实际 checkout，没有 PR base 时 scope 明确记为不适用。

也可以从仓库根目录运行以下命令，使用本 checkout 的实际 Gradle Test 运行类路径。
init 脚本只导出 :app:testArm64DebugUnitTest 已配置的类路径、测试类目录、
Java 启动器和 Git 来源；不猜编译输出目录，不将独立编译的旧生产类混入。
下面的必跑示例启用可选 read-plan，实际执行四条路线。

~~~sh
PHONE_MATRIX_BUILD="$PWD/../phone-delay-build"
PHONE_MATRIX_OUT="$PWD/../phone-delay-results"
(cd app/android && gradle --stacktrace \
  -I ../../tooling/phone_task_benchmark/ci-runtime.init.gradle \
  -PphoneBenchmarkRuntimeFile="$PHONE_MATRIX_BUILD/gradle-runtime.json" \
  :app:testArm64DebugUnitTest -x :app:compileFlutterBuildArm64Debug)
python3 tooling/phone_task_benchmark/build.py --part dart \
  --packages app/.dart_tool/package_config.json --out "$PHONE_MATRIX_BUILD"
python3 tooling/phone_task_benchmark/delay_sensitivity.py \
  --build "$PHONE_MATRIX_BUILD" --native-classpath "$PHONE_MATRIX_BUILD/gradle-runtime.json" \
  --out "$PHONE_MATRIX_OUT" --suite mandatory --include-read-plans
~~~

每次使用新的结果目录。mandatory 实际执行已选路线的 legacy 25 场景、四组各 24 场景
和持续 Loading 负控；同一路线、同一 M 的基线在一次批次内只执行一次。
负控必须真的尝试 task，且原最终 Search results 仍不能通过。
失败和未知仍输出全部行；每项比较的资格按下节规则分别判断。

独立手动工作流保留其 Android JVM 检查的退出状态。即使某项 JUnit 失败，已生成运行类路径时，
仍可执行测量并保存失败记录；测量不会把原检查变绿。
产物保存原始请求、返回、计数、断言、参数、账本、命令和源码标识，
同时把紧凑参数结果与逐题快请求排序输出到 job 日志。尚未实际执行的参数点没有数值结果。

## 输出与判断

results.json 保存每组的固定 24 键、三路线描述性总量和是否可比较。
cases.tsv 保留全部已选路线的成功/失败、null、计数和七项账本；
fast-requests.tsv 在每组内按快档请求次数降序排列全部 24 题，未知排最后。
summary.md 汇总总时间和各分项。

原有 task−逐步和 task−run 仍要求原三路线在固定 24 题上全部通过原目标，
而且全部 elapsed 已知、账本完整。新增 read-plan 的失败不会改写这条原有资格。

| 字段 | 判定范围 |
|---|---|
| eligible_for_comparison | 原 single、run、task 三路线 |
| eligible_for_read_plan_comparison | task 与 read_plan 两路线 |
| all_four_routes_complete | 四路线的目标与计时均完整 |
| delta_read_plan_ms | 仅新增比较有效时取实际 task−read_plan，否则为 null |

因此原三路线可比较不等于四路线完整；新增两路线有效也不证明原三路线通过。
read_plan 的计数、六段账本、失败和未知全部进入原始输出及独立汇总表。其变号区间只连接
自身相邻有效实测点，不能跨过失败或未知点。任务失败但仍有计数的行属于描述性前缀，
不能算完整收益；未知不会转成 0。主请求在各基线按原 ScriptedPhoneModel 请求计，在 task 路线按 MCP 入口计；
它们都不是物理主模型 POST。快请求来自生产 HTTP client.send。
正文范围沿用 task 基准的主侧 ToolOutput UTF-16 和快档实际观测正文两列，不以完整
prompt、JSON 包装或 token 替换。

## 实际寻找平衡区间

先运行四组必跑点。下一批粗网格固定 M 为 200、2000、5000、8000，
对每个 M 实际测试 F/M 为 0、0.1、0.25、0.5、0.75、1、1.5、2，并加入 C、D 的必跑值，
合计 34 个不同参数点。以下命令只列计划，不产生测量数据：

~~~sh
python3 tooling/phone_task_benchmark/delay_sensitivity.py --suite coarse --plan-only
~~~

核对必跑结果后，使用新的输出目录运行 --suite coarse。对每个固定 M，
报告只列相邻有效实测点之间发生符号变化的区间，以及真正测到差值为 0 的点。
遇到无效点不会跳过去连接区间；多个反复变号区间都保留。未测区间仍未知，
不假定快档延时与总时间、请求数或完成率全域单调。

要加密一个区间，必须用 --suite points --point MAIN_MS:FAST_MS 实际运行新点。
例如 --point 200:150 只是新增一次实验输入，不代表该值已接近平衡点。
所有阈值结论都应附已测边界与分辨率，不从固定轨迹公式外推真实手机速度。

## 首次粗网格后的 63 点细化

[首次粗网格 CI](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46843840007/job/143332909802) 实际运行了 34 个参数点及 legacy 控制。其 checkout 为 `91c58c77abd534f93cf78f81ee33a19f809b2036`（main `59fe5353` 与 `aaf9e423` 的合并），tree 为 `16fa9cb7d4efdb78c7632ed20eb64eaa4a6118cf`。本批使用现有 `--suite points` 入口，对六个实际变号区间各作 10 等分：

| 固定 M（ms） | 相对 run 的实际粗区间 F（ms） | 相对逐步的实际粗区间 F（ms） | 本批 F 步长（ms） | 去重点数 |
|---:|---:|---:|---:|---:|
| 2000 | 500–1000 | 1000–1500 | 50 | 21 |
| 5000 | 1250–2500 | 2500–3750 | 125 | 21 |
| 8000 | 2000–4000 | 4000–6000 | 200 | 21 |

两个区间的公共端点只执行一次，共 63 点：9 个已测端点在本批重新执行，另有 54 个新输入。三组 F/M 的采样间隔均为 2.5 个百分点。M=200 的八个粗点因原目标失败而不可比较，原失败记录保留，本批不细化它们。

每个点仍执行固定 24 题；同一 M 的两条基线只在本批内缓存，legacy 与持续 Loading 负控重新执行。原四次恢复上限、失败和未知语义、模型脚本及目标断言不变。只报告相邻有效实测点的变号区间和实测平局点，不断言连续零点或全域唯一性。

本批保留原 25 分钟 job 上限。点数选择参考粗网格实际墙钟，仅为调度估计，不是细化点的性能结果。比较前须核对新 CI 的实际生产源码、夹具、oracle 和 helper 与上述粗网格相同；若版本变化，分开报告。

该批已在 [63 点细化 CI](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46849606691/job/143351369666) 实际执行。checkout 为 `9e6c0ae0049ae27d579a10585635fcc12ddb6ced`（main `59fe5353` 与 `368a79a6` 的合并），tree 为 `9a7e7529f93695da55483b409833d9bf34b551fb`。63 点的固定 24 题三路线均完成，持续 Loading 负控仍失败；没有实测到差值恰为零的点。

## 整数毫秒候选的补充实跑

上批实际得到以下相邻变号区间。差值均为 task 减对应基线，单位为 ms：

| 固定 M | 相对 run 的 F 区间 | 两端实际差值 | 相对逐步的 F 区间 | 两端实际差值 |
|---:|---:|---:|---:|---:|
| 2000 | 800–850 | −400 / +1900 | 1050–1100 | −875 / +1425 |
| 5000 | 1875–2000 | −5080 / +795 | 2625–2750 | −2435 / +3315 |
| 8000 | 3200–3400 | −10 / +9190 | 4200–4400 | −1985 / +7215 |

补充候选保留以下 23 个唯一输入，随后与粗网格合并为同批实际执行：

| 固定 M（ms） | 本批 F（ms） |
|---:|---|
| 2000 | 800, 808, 809, 850, 1050, 1069, 1070, 1100 |
| 5000 | 1875, 1983, 1984, 2000, 2625, 2677, 2678, 2750 |
| 8000 | 3200, 3201, 3400, 4200, 4243, 4244, 4400 |

其中 12 个已测细网格端点在同批重跑，另有 11 个新输入。新位置来自已观测局部变化的算术估计；该估计只是假设性选点依据，不是实测结果，也不证明 Δ=0。尤其 M=8000、F=3200 相对 run 只领先 10 ms，必须用真实执行核对相邻整数。若新点失败、未知或没有形成变号，保留实测较宽区间，不插值补值，不声称连续零点或全域唯一性。

固定 24 题、四次恢复上限和 25 分钟 job 上限不变。M=200 的原失败记录保留。
新批比较前须核对实际 checkout 的生产源码、夹具、oracle 和 helper，并检查同批重跑端点，
不能预先沿用上批源码身份。

## 同批 57 点与可选 read-plan

该批从现有 `points_for("coarse")` 规则生成 34 点，与上表 23 点取联合集合，实际执行
57 个唯一点，包含 A–D；不是把历史数据拼入新表。独立手动工作流保留 `--suite points --include-read-plans` 复测入口。
每个点真实执行 task；single、run、read_plan 分别按本批的路线/M 缓存，legacy 与持续 Loading
负控重新执行。read_plan 的成功数、请求数和耗时取本批实际执行，不由历史 41 或 38 次请求推算。

本批接入新的主线生产源，全部已选路线必须使用同一实际 checkout。上述粗网格与 63 点细化
保留各自固定来源，不当作本批的执行结果。新增 read-plan 可能失败，四路线完整性与各项比较资格
分别输出；原三路线仍按原条件报告，不能为新增比较删题或放宽断言。

57 点与 read-plan 已在 [实际 CI run 46859846583](https://github.com/ccch1mneyyy/dsh-Go/actions/runs/46859846583/job/143386011407) 完成，
对应源头 `c7005a8bf128e7f3baac80f288a79148dc85b30f`、实际 checkout `aa1152a97b68b2eeff93cf3da0185fa3e182c521`。
固定 24 题中，B/C/D 的 read-plan 总时长分别为 89,745/203,745/317,745 ms，task 分别为
97,565/207,365/314,960 ms；A 四路线均因 slow-navigation 未完成而不可比较。
完整逐题表、六段账本、相邻实测变号区间与失败记录保留在该 run 的日志及 artifact。

这些是上述固定源码的结果，不是后来主线或新工作流的执行证据。原矩阵接线移入独立
手动工作流时，新手动矩阵尚未触发（NOT_RUN）；后续[replay B组](skill-replay.md)单独记账，
不能将它改称这57点已复测。普通 PR CI 不会自动重复矩阵实验。
