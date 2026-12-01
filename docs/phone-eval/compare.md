# 手机操控计数对比

`tooling/phone_compare.py` 用 Python 标准库比较两份合成设备基准，或两份开发者入口导出的原生任务 JSON。输出逐场景、逐指标的改前值、改后值、差值和百分比，不写评测运行日志。

## 使用

从仓库根目录运行；输出目录须已存在。省略 `--output` 时写到标准输出。

```sh
# 主报告：支持 benchmark-v1 与 benchmark-v2 相互比较。
python3 tooling/phone_compare.py before.tsv after.tsv --output comparison.md

# 事件桶附表：只能与同类附表比较。
python3 tooling/phone_compare.py before-events.tsv after-events.tsv --format tsv --output event-comparison.tsv

# 原生任务：两份文件各代表一个 native_task 窗口。
python3 tooling/phone_compare.py before.json after.json --scenario search-results --output native-comparison.md

# 轻量契约测试，全部数据为合成输入。
python3 -B -m unittest discover -s tooling -p 'test_phone_compare.py' -v
```

原生导出不携带评测题、设备配置、模型配置或版本。`--scenario` 只是两份原生导出的显示标签，默认为 `task`，不建立它们属于同一道题的证明。操作者须先核对题目、初始状态、设备 API、通道、主/后台屏、模型配置与确认方式；不能把不同配置的两次运行当成同一改动的因果效果。原生的 `completed=true` 只表示该原生窗口结束，任务成功仍由评测后置检查判断。

## 支持的输入

| 类型 | 首行或版本 | 对齐键 | 数值列 |
|---|---|---|---|
| 合成主报告 v1 | `# phone-device-benchmark-v1` | `scenario` | `model_calls, screen_reads, wait_ms, output_chars, user_wait_ms, elapsed_ms, confirmations` |
| 合成主报告 v2 | `# phone-device-benchmark-v2` | `scenario` | v1 原列，加 `capture_nodes, dispatches, handoffs, ocr_calls, events, wait_events, noise_events` |
| 合成事件附表 | `# phone-device-benchmark-events-v1` | `scenario, bucket_start_ms, event_type` | `events, wait_events, noise_events` |
| 原生 JSON | `schema_version=1`, `source=runtime_counter`, `completed=true`, `elapsed_scope=native_task` | 人工标签 | 已有导出中的计数与时间，缺证据时保留未知 |

TSV 必须使用上述版本对应的完整列顺序。空行和以 `#` 开头的说明行不作为数据；版本首行不能省略。v1 与 v2 共有列可比较，v1 缺少的新列显示 `unknown`。未知版本、未知列或少列会被拒绝，不能靠移动列位置继续读数。两种主报告可以互比；事件附表、主报告和原生 JSON 之间不能混比。

每个输入最多 16 MiB，须为 UTF-8。数值为非负整数，最大 `2^53-1`；原生 JSON 中未测得的数值为 `null`。脚本拒绝重复 JSON 键、非有限数、bool 冒充整数、重复场景/事件桶及不完整的原生窗口。错误仅输出固定错误码，不回显输入内容；返回码为 2。先完成两个输入的验证，再写输出；不允许把输出路径设为任一输入路径。

### 合成计数的范围

`model_calls` 是确定性脚本声明的模型轮次，目前一轮调用一个工具，不是 provider 的实际物理请求数。`screen_reads` 统计模拟驱动采帧，`wait_ms` 和 `elapsed_ms` 使用注入的假时钟，`output_chars` 按工具输出的 UTF-16 code unit 计数。`user_wait_ms` 是脚本给定的人类等待。

v2 的 `capture_nodes` 是每次模拟 capture 返回树的节点访问量总和，不能称为 Android 采集性能；`ocr_calls` 仅覆盖纯 OCR 边界对合成识别结果的处理，不能证明设备 OCR 已运行。`dispatches`、`handoffs` 和事件计数同样来自模拟驱动。

事件附表按场景起点的 1000ms 虚拟时间桶分组，事件类型限 `content_changed`、`window_changed`、`text_changed`。`wait_events` 表示经 `clock.waitFor` 交付的事件，`noise_events` 来自夹具标记；两者各自不超过 `events`，可以重叠。附表只保存实际交付的非零桶，没有每个场景的完整覆盖清单。因此某侧缺桶显示 `missing`，不会推断为零。时间桶变化可能只是事件移动到了另一桶，不能仅凭一桶下降判断总体减少。

### 原生字段的范围

当前 Dart 导出中的四个模型总指标为 `null`：durable `engine_attempt` 与物理请求不一一对应，预检失败可能发出零次请求，适配器内部重试可能发出多次请求。比较器不数 `model_requests` 数组，也不把尝试中已报告的 usage 相加冒充完整总用量。若未来生产者提供完整计数，已有 `metrics` 数值会原样比较；缓存输入仍是输入的一部分，不再加到 `input_tokens` 上。

| 比较列 | 来源与缺失处理 |
|---|---|
| `model_calls`, `input_tokens`, `output_tokens`, `cached_input_tokens` | 只读顶层 `metrics` 的对应数值；`null` 保持未知 |
| `tool_calls` | 原生记录的总调用次数，即使调用明细因上限截断也保留总数 |
| `output_chars` | 仅在调用明细完整时求 `calls[].response_chars` 之和；截断则未知 |
| `elapsed_ms` | 原生任务窗口的单调时钟时长；不是完整评测题耗时 |
| `phone_ms` | 工具调用区间并集扣除人类等待交集后的时间 |
| `user_wait_ms` | 原生窗口内人类等待区间的并集 |
| `model_engine_ms` | 原生窗口扣除前两项后的余量，包含引擎与调度，不是模型服务时间 |
| `screen_reads`, `wait_ms` | 此导出没有完整证据，始终未知，不从 `phone_ms` 或步骤前缀猜算 |

`calls_truncated=true` 时 `output_chars`、`phone_ms`、`model_engine_ms` 均为未知。`waits_truncated=true` 表示等待证据不完整，既可能是达到上限，也可能是乱序/未见起点；此时三个时间分区全部未知，`elapsed_ms` 仍可比较。已知的三个分区须加和等于 `elapsed_ms`。

`engine_model_ms` 使用引擎事件自己的时钟，且覆盖逻辑回合的区间；它不参与原生时间比较。脚本不输出误操作或主屏受扰的自动结论，两项仍须按评测记录器的人工证据规则收集。

## 输出解释

差值为 `after − before`，减少显示负数。仅两侧数值都已知时计算差值；百分比为 `100 × (after − before) / before`，用十进制四舍五入保留两位。改前为零时百分比显示 `unknown`，包括零到零。

- `unknown`：该指标缺少证据或当前导出不提供，不能当作零。
- `missing`：该侧没有对应场景或事件桶，不能计算配对差值。
- `+0`：两侧确实都有相同的已知数值。

输出按场景排序，事件附表再按数值桶起点及事件类型排序。Markdown 适合阅读，TSV 用 `# phone-counter-comparison-v1` 标识并带 `source` 类型说明。脚本不合计不相容场景，不生成成功率，也不从计数差值宣称任务安全或真机提速。真实比较结论须与对应版本的完整评测后置检查和设备证据一起审阅。
