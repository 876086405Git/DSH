# SPreset 与 Helper App 宿主接线契约

定义 `package:dsh_tavern`（`lib/src/spreset.dart`、`engine_spreset.dart`、`engine_helper_*.dart`）与 Flutter/WebView 宿主页面之间的协议边界。被 `packages/dsh_tavern/pubspec.yaml` 引用。

## 1. SPreset 宿主接口与同页要求

已有 `TavernScriptHost` 额外实现 `TavernSPresetScriptHost`（`evaluateSPreset` / `releaseSPresetSession`）与可选 `TavernSPresetRequestObserver`（`observeSPresetRequest`），仍通过 `engine.scripts.attachHost(host)` 注入。

- **同页持久 Realm**：App 将 `assets/spreset_page_runtime.js` 挂载到用户脚本实际运行的持久 WebView 页面（共享 `localStorage` 与 `TavernHelper`/`SillyTavern` facades），禁止每次求值新建空白页或孤立 iframe。
- **JSON 求值协议**：`request.toJson()` 携带 `requestId`（响应原样回传）、`chatId`、`generationId`、`sessionScope`（每次生成实例唯一前缀，不可用可复用的 `generationId` 替代）、`sessionId`（生成结束后按此键调用 `releaseSPresetSession` 释放状态）、`stage`、`identifier`、`kind`、`source`、`cacheKey`。

## 2. Helper 生成桥协议

App 等待 `GENERATION_REQUESTED` 监听器完成后，用最终 config 构造 `TavernHelperGenerateRequest.fromJson` 或 `TavernHelperRawRequest.fromJson`，分别调 `bridge.generate` / `bridge.generateRaw`（入口深拷贝 config，保留 Helper 子类型标记，不可退化为普通 `TavernScriptGenerateRequest`）。

| 字段 | 契约 |
|---|---|
| `generation_id` | 非空原样使用，否则生成新 ID；活跃重复 ID 拒绝；已取消但载体未排空的旧 ID 可复用，收尾按 record 身份校验 |
| `user_input` | 默认空串；单次基础宏 → prompt USER regex（跳过 writeBack）；为空回落 `send_if_empty.trim()` |
| `should_stream` / `should_silence` / `should_return_reasoning` | 均默认 `false`；`should_return_reasoning` 只改返回形状，不关模型推理 |
| `max_chat_history` | `'all'` 或有限整数；控制实际纳入历史条数 |
| `custom_api` | 每请求覆盖路由与 provider 参数，不影响全局设置 |

## 3. 图片阶段与失败分类

- 宿主须区分图片预处理失败、单图/总量预算超限与传输错误，不得吞并或伪造成功。
- `raw` 模式显式 `user_input` 数组准入与仅 `history` 承接顶层数组保持严格分离，避免角色错位或丢失多模态块。

## 4. PromptManager 与 `separate_chat_history` 拓扑

- `separate_chat_history` 的保存与消费严格绑定当前请求拓扑，与条件后处理及 `raw` 路径隔离；`partial` / `dryRun` 不污染持久状态或消费真实配额。
- 上游行为参照与源字节校验清单见 [HELPER-GENERATION-SOURCES.json](HELPER-GENERATION-SOURCES.json) 与 [../tool/st_differential/README.md](../tool/st_differential/README.md)。
