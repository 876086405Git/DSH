# Gemini OpenAI 兼容端点的工具调用签名

[#2308](https://github.com/ccch1mneyyy/dsh-Go/issues/2308) 报告 Gemini 接收首轮请求后，在工具结果回传时因缺少签名拒绝下一次请求。DSH 0.2.2-rc.1 锁定的 pi-ai 1.5.0 在接收流式工具调用和生成下一轮 OpenAI 请求时都丢掉了对应字段。

`piai-google-tool-signature.diff` 复用已有的 Google 官方 OpenAI 端点判定。每个工具调用收到的第一个非空字符串 `extra_content.google.thought_signature` 原样存入该调用的 `thoughtSignature`。DSH 已通过 `replayState` 保存、还原这个字段。向同一 Google 端点回放工具调用时，适配器按调用还原签名。没有签名的并行调用保持原样。旧会话还可能把 OpenAI 兼容渠道的加密 reasoning detail 保存到同一字段。适配器沿用 pi-ai 对该历史格式的识别，避免换端点后将它回填到 Google 工具调用；其他不透明字符串（包括 JSON 字符串）仍逐字回放。已经丢失签名的历史记录无法补回。

运行下列命令可检查真实 pi-ai 数据流和 OpenAI SDK 请求构造。测试在 fetch 边界返回流式工具调用，在应用侧加入对应工具结果，再捕获第二次请求中的调用内容；两个跨端点用例均使用相同的 provider 和 model 标识。

```sh
DSH_TEST_PREFIX=/path/to/patched-prefix node --test runtime/tests/piai-google-tool-signature.test.mjs
```
