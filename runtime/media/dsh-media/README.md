# @ccch1mneyyy/dsh-media

DSH Go 主机侧媒体生成插件（`0.3.0`，兼容 DSH `0.2.1-rc.4` 与 `0.2.2-rc.1`）：提供生图、一句话改图、后台生视频与任务恢复；密钥留存 Host credentials，原件落盘当前工作区，命名空间固定 `dsh-media`。设计总纲见 [docs/design/media-generation.md](../../../docs/design/media-generation.md)，变更日志见 [CHANGELOG.md](CHANGELOG.md)。

## 工具与支持范围

- 注册工具：`generate_image`、`edit_image`、`generate_video`、`get_media_result`、`resume_media`，结果沿用冻结的 `tool/result.meta["dsh-go/media"]` v1。
- 费用保护与取消均按上游服务实际能力约束，不支持远程取消的服务不伪造取消成功。

## 参数头语法（v1）

- 仅当前用户消息**首行开头**识别为生成指令：前缀 `〔生成图像` 或 `〔生成视频`，紧随字符须为 `〕`、`·`、空白或行尾，否则返回 `null`。
- 权威共享测试样例：`app/test/media/fixtures/header_grammar_v1.json`。`src/header.js` 与 `src/config.js` 共用同一目录模型 label/ID、ratios 与 qualities 校验，错误以简短中文提示且不回显敏感输入。

## 目录暴露契约（`dsh-go/media/catalog` v1）

- App 从解析后的 Schemastery 图结构读取外层 `services` 字段元数据（不可硬编码 JSON uid，也不可只读 `services.effective.meta.extra`）：
  `schema.fields["services"].meta.extra["dsh-go/media/catalog"]`
- 包含 `v: 1`、`revision`、`capabilities`、`limits`（`maxN: 4`, `promptUtf8Bytes: 4096`）、`models`（含可选视频字段 `durations`/`resolutions`/`videoSizes`/`defaultSize`/`requiresRef` 与 `editOnly`）、`presets` 与 `profiles`（仅作 Host 适配，禁止模型透传任意字段）。

## 验证与发包流程

```sh
# 单元测试
(cd runtime/media/dsh-media && npm test)
```

发包顺序（使用具备 `Read and write (publish and stage)` 与 Bypass 2FA 的 granular token）：
1. 本地验证 `npm pack --dry-run`（仅含 `package.json` `files` 白名单，无测试/凭据/开发依赖）并确认测试全绿。
2. 正式发布 npm 后核对 registry SHA-512 与本地 tarball SHA-256。
3. 仅在 npm 发布验证完成后，再更新 `market/plugins/@ccch1mneyyy__dsh-media.json` 的 `version` 并重建市场索引（见 [market/README.md](../../../market/README.md)）。
