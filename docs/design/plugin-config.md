# 插件配置的原生页（`plugin-config`）

职责：定义 App 原生渲染并编辑第三方插件完整配置（含非 volatile 字段）的双数据源协议、安全白名单与凭据绑定边界。供 [docs/plugins/native-for-free.md](../plugins/native-for-free.md) 与实现模块对照。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 线格式与错误码 | `packages/dsh_client/lib/src/plugin_config_api.dart` |
| 状态、白名单与双源适配 | `app/lib/state/plugin_config/`（`plugin_config_api.dart`, `plugin_config_scope.dart`, `plugin_config_state.dart`, `plugin_config_entries.dart`） |
| 原生配置表单 UI | `app/lib/ui/plugins/config/plugin_config_page.dart` |

## 1. 双数据源与能力探测

DSH 内核 `settings/describe` 与 `settings/mutate` 仅投影/写入 `.volatile()` 字段。App 自动在两套数据源间选择：

- **Bridge 模式（`BridgePluginConfigApi`）**：主机提供 `/dsh-go/v1/plugin-config` 时使用，背后经引擎 `ConfigEditor` 写 `cordis.patch.yml` 并由 Loader 协调生效（支持普通与 volatile 字段）。
- **Volatile 回落（`EngineSettingsPluginConfigApi`）**：首次探测返回无 code 的 404（旧桥/无桥）或经 Relay 中转（无 HTTP 通道）时使用，直走 `settings/describe` + `settings/mutate`。仅在主机重启（`HostReady`）后重新探测；非 404 错误（如 503）显式报错不静默降级。

## 2. Bridge HTTP 路由与错误码

基路径 `/dsh-go/v1/plugin-config`（强制经 Bridge 鉴权与路由守卫，不进 `openRoutes`）：

| 路由 | 语义 |
|---|---|
| `GET /dsh-go/v1/plugin-config` | 目录与能力探测：返回 `entryId`, `package`, `label`, `state`, `configurable`, `reason`, `owner`, `bundle`, `kind`, `source`, `writable`。 |
| `GET /dsh-go/v1/plugin-config/<entryId>` | 按条目延迟加载 schema（`uid/refs` 图，live 节点带 `meta.volatile`）与不透明字符串 `revision`。 |
| `POST /dsh-go/v1/plugin-config/<entryId>` | `{revision, ops}`（set/unset）；live 字段即改即发，普通字段攒到「保存」一次提交；以响应新条目与新 `revision` 为准。 |
| `credentials/describe` · `set` · `unset` | 与 `credentialRef` 绑定的密钥独立事务写入，值从不回显；**裸 `role('secret')` 字段拒绝落入 profile YAML**。 |

- **错误码约定**：`400 invalid-operation`、`404 entry-unavailable`、`409 conflict`（重读刷新 revision）、`409 overridden`（配置文件固定）、`409 apply-failed`（已恢复旧配置）、`422 invalid-config`（按 `path` 标错）、`500 recovery-failed`（需重读并支持恢复原设置）、`503 host-unavailable`；超时/断线先重读再决定是否重试，绝不自动重放，且 UI 仅使用 App 自身文案不直显主机原文错误。

## 3. 安全白名单不变量（默认拒绝，`plugin_config_scope.dart`）

Bridge 覆盖整个 profile（含 `webserver`/`sandbox-policy`/`dsh-app-phone` 等核心条目），**服务端与客户端双重白名单取交集，任一方拒绝即拒绝**：

1. 条目 E 仅当属于已启用且无错误的合格 bundle B（`B.enabled && B.error == null && ((B.official && B.optional) || (B.installed && B.source != null))`），且 `rowId == E.entryId` 在所有已开启 bundle（含核心层）中唯一声明、包名匹配、服务端 `owner ∈ {optional, installed}` 且 `kind == plugin` 时放行。
2. **仅认主机已确认的最新清单**：刷新中、乐观开关未确认、读取失败、跨连接/跨身份缓存一律处于非 `confirmed` 态，拒绝全部读写与凭据操作。
3. **凭据同受范围约束**：`credentials/*` 仅允许操作范围内已读插件表单声明的 `credentialRef`。
4. **四层强制执行**：列表/搜索、状态层、写入层（发请求前校验抛 `PluginConfigFailure`）与页面层均独立校验。
5. **唯一的核心行例外：MCP 服务器行**。`mcp-server-*` 行（模块 `@deepseek-ai/dsh-mcp-manager/server`，解析到安装自带的管理器包，顶层条目）以 `kind: mcp-server`、`owner: core` 列出：只读写高级项（`toolLoading`、三种超时、`reconnect`、已登录服务器的 `oauth.requestTimeoutMs` / `oauth.authorizationTimeoutMs`），其余字段和 `oauth` 本身拒绝（400），越界值带路径拒绝（422）。基本项仍只走 `connectors/saveServer`。App 只为改过的项发操作，`reconnect` 也逐个子项发；清空的项发 `unset`，恢复成下层（profile 插入时）的值，没有就去掉、用 Host 默认值，和输入框里浅色提示的值一致。App 的插件设置清单不收这类行（owner 是 core），只有自定义服务器的「高级」页用它（`app/lib/ui/plugins/mcp/mcp_server_advanced_page.dart`）；验证 `node --test runtime/tests/plugin-config-mcp-server.test.mjs`。

## 最小验证命令

```bash
(cd packages/dsh_client && dart test test/plugin_config_api_test.dart)
(cd app && flutter test test/plugin_config/)
```
