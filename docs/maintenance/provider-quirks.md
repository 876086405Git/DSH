# 上游模型 Provider 兼容补丁与边界

汇总 DSH 引擎中针对上游模型服务与 SDK（`@earendil-works/pi-ai`、`@deepseek-ai/dsh-llm-deepseek`）的长期有效兼容契约。各补丁对应 `runtime/patches/` 公共链（Android 与 OHOS 同位登记）及同名测试；无真实 `DSH_TEST_PREFIX` / `DSH_PREFIX` 时单测会 skip，不得记为通过。

## 1. Bedrock Converse 缓存用量证据（`piai-bedrock-usage-evidence.diff`）

- **契约**：AWS Bedrock Converse 的 `metadata.usage.inputTokens` 不含缓存读写，总输入为 `inputTokens + cacheReadInputTokens + cacheWriteInputTokens`。
- **行为**：在 `observedPiUsage` 中把 `metadata.usage` 的 `inputTokens`、`outputTokens`、`cacheReadInputTokens`、`cacheWriteInputTokens` 经 `field()` 透传到 `reported`；显式 `0` 保留，缺省可选字段保持缺失，不从 `totalTokens` 或 `cacheDetails` 重复计数。
- **验证**：`DSH_TEST_PREFIX=<prefix> node --test runtime/tests/piai-bedrock-usage-evidence.test.mjs`。

## 2. 百炼 / 千问 Chat 系统消息角色（`piai-dashscope-system-role.diff`）

- **契约**：百炼与千问 OpenAI Chat Completions 端点要求系统消息角色为 `system`（拒绝 `developer`），对声明思考能力（`reasoningEfforts`）的模型需关闭自动 `supportsDeveloperRole`。
- **匹配范围**（HTTPS 默认端口，大小写及显式 `:443` 等价）：
  - `/compatible-mode/v1`（可带尾 `/`）：`dashscope.aliyuncs.com`、`dashscope-intl.aliyuncs.com`、`cn-hongkong.dashscope.aliyuncs.com`、`maas.qianwenaiapi.com`、`cn-beijing.maas.qianwenaiapi.com`、`{workspace}.{region}.maas.aliyuncs.com`。
  - `/v1`（可带尾 `/`）：`coding.dashscope.aliyuncs.com`、`coding-intl.dashscope.aliyuncs.com`（Coding Plan）。
- **边界**：显式 `model.compat.supportsDeveloperRole` 始终覆盖自动判定；Responses 协议、非默认端口、HTTP 及其他域名/路径不受影响。
- **验证**：`DSH_TEST_PREFIX=<prefix> node --test runtime/tests/piai-dashscope-system-role.test.mjs`。

## 3. Gemini OpenAI 兼容端点工具调用签名（`piai-google-tool-signature.diff`）

- **契约**：流式接收 Google OpenAI 兼容端点的工具调用时，将首个非空字符串 `extra_content.google.thought_signature` 原样存入 `thoughtSignature`（由 DSH `replayState` 持久化）。
- **回放边界**：向同一 Google 端点回放时按调用还原签名；无签名并行调用保持原样；沿用 pi-ai 对旧 OpenAI 加密 reasoning detail 的识别，避免跨端点错填。已丢失签名的旧历史不补回。
- **验证**：`DSH_TEST_PREFIX=<prefix> node --test runtime/tests/piai-google-tool-signature.test.mjs`。

## 4. Mistral 原生端点可选 `store` 字段（`piai-mistral-openai-store.diff`）

- **契约**：仅对 `https://api.mistral.ai/v1`（可带尾 `/`、默认端口）的自定义 OpenAI Chat Completions 请求，将自动 `supportsStore` 设为 `false`，避免服务端以 422 拒绝 `body.store: false`。
- **边界**：显式 `model.compat.supportsStore` 优先；不扩大到 `/openai/v1/chat/completions` 或其他代理，不改动其他字段或地址。
- **验证**：`DSH_TEST_PREFIX=<prefix> node --test runtime/tests/piai-mistral-openai-store.test.mjs`。

## 5. 工具调用缺失 ID 补齐（`piai-tool-call-id.diff`）

- **契约**：自定义 OpenAI 兼容服务到流结束仍未给出工具调用 `id` 时，在共用 pi-ai 适配器 `toStreamChunks()` 的 `toolcall_end` 出口补 `call_<epochMs>_<contentIndex>`，保证 JSONL V4 的 `tool/call` 与 `tool/result` `toolCallId` 非空且匹配。
- **边界**：流中补发的正常 ID 不受影响；不修复已写坏的旧日志。
- **验证**：`DSH_PREFIX=<prefix> node --test runtime/tests/piai-tool-call-id.test.mjs`。

## 6. 空工具名历史的请求投影（`empty-tool-name-replay.diff`）

- **契约**：历史记录中存在工具名恰为 `""` 的调用及配对错误结果时，仅在两个发送出口将空 `name` / `toolName` 投影为 `"unknown"`：
  - pi-ai `model.api === "openai-completions"` 发送上下文；
  - DeepSeek Messages 的 `assistant -> tool_use` 投影。
- **边界**：非空名称不 trim/重写；调用 ID、参数、错误正文、持久日志和 `replayState` 均保持原样，不注册或执行新工具。
- **验证**：`DSH_TEST_PREFIX=<prefix> node --test runtime/tests/empty-tool-name-replay.test.mjs`。

## 7. DeepSeek Messages 合法拒答与无名错误帧

- **`deepseek-refusal.diff`**：`message_delta.stop_reason === "refusal"` 归类为 `kind: "error"` + `LlmError(code: "REFUSAL")`；先发最终 `usage` 再 `finish`，不附成功 `replayState`，不触发 `auth.onRequestError` 且不默认重试；其他未知 reason 仍抛 `MALFORMED_RESPONSE`。
  - 验证：`DSH_PREFIX=<prefix> node --test runtime/tests/deepseek-refusal.test.mjs`。
- **`deepseek-unnamed-stream-error.diff`**：无 SSE `event` 名、JSON 缺顶层 `type` 但含 `error.message` 字符串的 data 帧，在 `parseSse` 的 type 校验前转交 `providerError`（默认分类 `SERVER`，`AUTH`/`QUOTA`/`RATE_LIMIT` 仍优先），保留服务端错误文本。
  - 验证：`DSH_PREFIX=<prefix> node --test runtime/tests/deepseek-unnamed-error.test.mjs`。

## 8. 自定义 OpenAI Responses 路由手动 CLI 门禁

- **入口**：`DSH_PREFIX=<prefix> [DSH_EVIDENCE_DIR=<empty-dir>] node runtime/tests/piai-responses-cli-live.mjs`。
- **检查**：通过本地 loopback 合成 Responses SSE，覆盖分片 function call arguments → 真实 `todo_write` 工具执行 → 续轮 `function_call` / `function_call_output` `call_id` 严格匹配 → 正常完成（含 60s watchdog 清理，不进默认 CI）。
