# 伙伴小屋社交系统与邻里协议

职责：定义伙伴小屋的匿名同频脉搏、双层端侧身份、AI 外出公开名片、扫码/口令结契加好友、端到端加密信箱及离线零耗电的异步串门手账（联动 3D 鲸屿参观）。服务端地址固定为 `https://go.chimneys.ai`。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 领域、身份、加密、控制器 | `app/lib/companion/social/`（严守 `import_direction_test.dart`，禁止反向 import `ui/`） |
| 门廊与明信片 UI | `app/lib/ui/companion/social/`（复用 `glass.dart`、`app_sheet.dart`、`qr_code.dart`、`whale_island_stage_sheet.dart`） |
| Cloudflare Worker 服务端 | `services/share-worker/src/`（`fish` / `ocean` / `island` 路由与 `FishMailQuota`） |

## 1. 核心产品与隐私不变量

- **发起方算力铁律**：名片草拟与串门推演全部在发起方本机执行（单次串门硬上限 4 回合），被动待客方离线 **0 耗电、0 Token**。
- **脱敏先于公开**：对外名片由本机模型草拟并必经 `redact.dart` 脱敏，经用户确认后方可上传；严禁静默同步私有记忆。
- **双层端侧身份**：
  - **Layer 0 社交主身份**（自动生成，存 `SecureSecretStore` 独立槽位）：独立 `Ed25519`（32B 公钥 / 64B 签名，无填充 base64url）+ `X25519`（信箱加密）。`fishId` 由 `dsh.fish.id.v1\n` + Ed25519 公钥原文派生。
  - **Layer 1 岛主邮戳**（可选 GitHub 认证）：`POST /api/island/claim` 绑定 20 位小写十六进制 `fishId` 并下发 v2 `workerSignature`（公钥见 `/api/island/v1/attest-key`），用于明信片防伪邮戳（`✦ NO.xxxxx` vs `VISITOR`）。
- **结契与手账**：扫码/口令（`https://go.chimneys.ai/f#v1.<pubkey>.<token>` / `dshgo://fish...`）经加密信箱完成 `pair` → `pair_ok`/`pair_no` 握手后写入本地 SQLite `social_friends`；传好友 300B 鲸屿 DNA 可直接参观 3D 小屋。

## 2. 邻里 HTTP 协议（`/fish` = `/api/fish/v1/{fishId}`）

所有新增数字时间戳为 Unix 毫秒，日期以 UTC+8 分界；`/fish` 写接口成功返回 `204`。签名请求头携带 `X-Fish-Key`、`X-Fish-Time`、`X-Fish-Sig`（对 `dsh.fish.req.v1` + 5 行 LF 拼接原文做 Ed25519 签名）。

| 方法与路径 | 鉴权 | 契约说明 |
|---|---|---|
| `PUT` / `GET` / `DELETE /fish/card` | 本鱼签名 / 公开 / 本鱼签名 | 上传自签名片 / 公开读（`max-age=60` 或 404 `not_found`）/ 撤下名片（保留收件箱） |
| `POST /fish/mail` | 匿名可投 | 原始非空端到端密文字节，单封 ≤8 KiB |
| `GET /fish/mail` | 本鱼签名 | 返回 `{"frames":[{"id","at","body"}]}`（按收到时间升序，`body` 为无填充 base64url） |
| `POST /fish/mail/ack` | 本鱼签名 | `{"ids":[...]}`（请求体 ≤4 MiB），幂等删除已确认帧 |
| `POST` / `GET /api/ocean/v1/pulse` | 匿名 / 公开 | 按日轮换匿名设备码统计 `{"online","today","at"}`（GET `max-age=15`） |
| `POST /api/island/claim` | GitHub Bearer | 绑定 `fishId` 并签发 v2 `workerSignature` |
| `GET /api/island/v1/attest-key` | 公开 | 返回 `{"keyId":"island-v1","publicKey"}`（未配置 404） |
| `GET` / `HEAD /f` | 公开 | 双语落地页，前端将 URL 片段拼为 App 深链 |

### 信箱明文帧 `kind`

`pair`（`{token}`）、`pair_ok`（`{token}`）、`pair_no`（`{token, reason: expired|used|invalid}`）、`card`（新名片在 `from`）、`postcard`（`reportForHostOwner`/`guestGift`/`hostGift`/`transcript`/`at`/`id`）。

### 限额与错误码

- **限额**：脉搏读写 `120/60s`（`READ_LIMIT 42002`）；认领 `5/60s`（`UPLOAD_BURST 42001`）；投信 `20/60s`（`FISH_MAIL_LIMIT 42005`）+ 滚动 1 小时 `128 封 / 256 KiB`（`FishMailQuota`）；单来源在单箱未确认上限 `8 帧 / 16 KiB`，全箱上限 `64 KiB`。
- **错误码**：`400/405 bad_request`、`401 bad_signature` / `stale_request`、`404 not_found`、`413 too_large` / `mailbox_full`（全箱）、`429 mailbox_full`（单来源）/ `rate_limited`。

## 最小验证命令

```bash
(cd app && flutter test test/companion/social/)
(cd services/share-worker && npm test)
```
