# 分享码与托管对话链接

职责：定义插件/配置分享码（`dshgo://share/*`、`.dshgo` 文件）与端到端加密托管对话链接（`https://go.chimneys.ai/c/<id>#k=<key>`）的格式、加密边界、Worker API、限速过期与 Cloudflare 资源拓扑。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 分享码编解码与导入导出 | `app/lib/share_code/`（`share_codec.dart`, `share_models.dart`, `share_link.dart`, `conversation_share.dart`, `replay_viewer.g.dart`）、`app/lib/ui/share_code/`、`app/lib/ui/share/` |
| 托管对话客户端与端到端加密 | `app/lib/share_hosted/`（`hosted_client.dart`, `hosted_config.dart`, `hosted_crypto.dart`） |
| 深链与落地页 | `app/lib/links/app_links.dart`、`app/tool/make_replay_viewer.py`、`site/share/{index.html,share.js,viewer.js}` |
| Cloudflare Worker 服务端 | `services/share-worker/src/`（`index.ts`, `routes.ts`, `api.ts`, `download-page.ts`, `stats.ts`, `github.ts`）、`services/share-worker/wrangler.jsonc` |

## 1. 分享码与 `.dshgo` 文件

| 载体 | 格式 | 用途 |
|---|---|---|
| App 深链 | `dshgo://share/<kind>?p=<code>` / `dshgo://share/profile?gist=<id>&c=<sum>` | App 间直接拉起导入（`kind`: `plugin` / `profile`） |
| 网页落地页 | `https://go.chimneys.ai/share/#p=<code>`（兼容旧 `go.dshtui.com/share/` 与 GitHub Pages） | 聊天软件转发预览并唤起 App |
| 本地文件 | `*.dshgo`（`application/vnd.dshgo+json`） | 分享面板存文件、微信等工具转发 |

- **安全不变量**：配置导出必须经 `settings_sanitizer.dart` 剥离全部 API Key / token / 凭据；对话分享导出必经脱敏器；导入覆盖本机配置前先建 `restore_point.dart` 还原点。

## 2. 托管对话链接（端到端加密）

- **端到端加密铁律**：明文在 App 本地压缩加密后上传密文，解密密钥仅放 URL fragment（`#k=<key>`）从不发往服务端；网页查看器拉取密文在浏览器本地解密，点击「用 dsh-go 打开」跳转 `dshgo://go.chimneys.ai/c/<id>#k=<key>`。
- **Worker HTTP API**（`https://go.chimneys.ai`）：

| 路由 | 请求 / 鉴权 | 响应与限制 |
|---|---|---|
| `POST /api/v1/c?ttl=7d\|30d\|forever` | `application/octet-stream` 密文（≤20 MB，缺省 `30d`） | `201 {id, deleteToken, ...}` |
| `GET /api/v1/c/<id>` | 公开 | `200` 原始密文，或 `404`（不存在/已删/过期） |
| `DELETE /api/v1/c/<id>` | `Authorization: Bearer <deleteToken>` 或 `X-Admin-Key` | `204`（`401`/`403`/`404`） |
| `GET /api/github/stars` | 公开代理 | `200 {stars}`（由 Worker 查 GitHub API，访客免直连） |

- **TTL 路由与 R2 生命周期**（按 ID 首字符分桶前缀）：`7d/`（`0-9 A-J`，7 天过期）、`30d/`（`K-Z a-d`，默认 30 天过期）、`keep/`（`e-z`，永久）。
- **限速（按 IPv4 / IPv6 `/64`）**：上传短时 `5 次/分钟`（`UPLOAD_BURST 42001`）+ `20 次/小时`（KV `QUOTA` 仅计成功）；读取/删除 `120 次/分钟`（`READ_LIMIT 42002`）；匿名统计见 `42003`；管理员删除不限。

## 3. Cloudflare 资源拓扑

| 资源 | 标识与职责 |
|---|---|
| Worker & 域名 | `dshgo-share` → `go.chimneys.ai`（公开下载桶域名 `dl.chimneys.ai`） |
| R2 桶 | `dshgo-share`（私有：托管密文、工坊状态）；`dshgo-dl`（公开读：发版产物、工坊公开包、`market/` 索引） |
| KV / Durable Object | `dshgo-share-quota`（限额）；`BetaGuard`（内测通道）；`StatsSalt`（日轮换匿名盐） |
| Analytics Engine | `dshgo_downloads`、`dshgo_checks`、`dshgo_usage`（不存 IP，统计维度见 [usage-metrics.md](usage-metrics.md) 与 [../release.md](../release.md)） |
| Secrets（仅仓库外） | `ADMIN_KEY`、`BETA_SECRET`、`USAGE_SECRET` |

## 最小验证命令

```bash
(cd app && flutter test test/share_code/ test/share_hosted/ test/share/)
(cd services/share-worker && npm test)
```
