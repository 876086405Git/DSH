# DSH Go 插件市场

> 初版 2026-10-30，2026-12 更新（解耦双视图、10 分类 + 18 标签规范、DSH Market Pro 默认社区源、chimneys.ai 域名、`MarketStats` 互动热度 / 免登录点赞 / 口碑短签 / 4 种排序）。App 市场状态在 `app/lib/state/plugins_state.dart`、`app/lib/state/plugins/plugin_market.dart` 与 `app/lib/state/market_stats.dart`，界面在 `app/lib/ui/plugins/market_tab.dart` 与 `app/lib/ui/plugins/engagement_widgets.dart`。生图生视频插件见 [media-generation.md](media-generation.md)。

## 1. 已定的事（owner，10-30）

| # | 决定 |
|---|---|
| D1 | 官方插件发在 npm 作用域 `@dsh-go`（组织）；组织建不了时用个人作用域 `@ccchimneyyy` |
| D2 | **自动上架**：提交通过自动检查就合并上架，不等人工；检查出的风险**标给用户看** |
| D3 | 生图生视频插件**不预装**进本机运行时，从市场一键装 |
| D4 | 提交走 GitHub |
| D5 | 媒体插件既生图也生视频 |

## 2. 双视图与数据源架构

市场页采用**解耦双视图**设计，两个视图独立加载、互不阻塞，各自维护分类与标签筛选状态：

| 视图 | 收录范围 | 数据源 | 卡片标记 |
|---|---|---|---|
| **DSH Go 市场**（默认） | 官方市场索引全量条目，页内提供范围筛选（全部 / 官方 / 适配 DSH Go） | 官方索引（`officialMarketProvider`） | `tier: official` 标「官方」；`tier: community` 且 `dshGo.adapted` 标「适配 DSH Go」；其余已收录社区包无分级标记 |
| **社区目录** | 第三方社区发现全量，与官方索引叠加合并 | 默认 **DSH Market Pro**，支持页内一键切换 **dshfind** | 同名包命中官方索引时沿用官方标记、锁定版本与风险标记 |

同一个包同时出现在官方索引和第三方社区目录里时，以官方索引的条目为准（锁定版本、风险标记、适配能力与双语介绍）。第三方社区目录加载失败时绝不阻塞「DSH Go 市场」视图。

### 第三方社区目录源（内置双源可切换）

两类源均为第三方维护的 format-1 发现索引，**非 DeepSeek / DSH Go 官方，收录不代表安全审查**：

- **DSH Market Pro（默认）**：
  - 主地址：`https://dsh-market-pro.com/index.json`
  - 镜像回退链：`https://fastly.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json` → `https://cdn.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json` → `https://bruc3van.com/dsh-plugins/index.json`
  - 归属与许可：由 Bruce Van 以 MIT 协议开源维护（`bruc3van/awesome-dsh-plugin-pro` / `dsh-market-pro`）。
  - 特点：分类清晰、附带国内可达镜像，同时包含 npm 包与 Git 仓库源（Git 源安装需主机可访问 GitHub）。
- **dshfind（备选一键切换）**：
  - 地址：`https://api.dshfind.com/market/dsh-index.json`
  - 特点：覆盖全量 npm 插件包（均为 npm 源），但国内直连可能受阻。

## 3. 数据：两个文件与分类/标签契约

都由市场仓库的 CI 生成，发到 GitHub Pages（`MARKET_SOURCE_URL`，默认 `https://ccch1mneyyy.github.io/dsh-go-market/`）。完整扫描证据 `audit.json` 仅在 GitHub Pages 公开提供（`https://ccch1mneyyy.github.io/dsh-go-market/audit.json`）；App 消费的两个目录文件不直接读 GitHub Pages：

```
GitHub Pages（publish.yml，约每 10 分钟定时构建/发布）
  → Worker 的 Cron（每 10 分钟，src/market.ts publishMarket）：取两个文件，一起校验（validateCatalog）
      通过 → 写到公开桶 dshgo-dl 的 market/index.json、market/dsh-go.json
             （application/json; charset=utf-8，Cache-Control: public, max-age=300），
             同一份快照也存进 Worker 自己的缓存（KV）
      失败 → 什么都不写，桶里和缓存里还是上一份
  → https://dl.chimneys.ai/market/…   App 优先读这里（CDN 按 max-age 缓存，不经过 Worker）
  → https://go.chimneys.ai/market/…   Worker 照常提供同一份快照，作为后备；
                                       旧版请求会被 Redirect Rule 302 到 dl（带 Origin 头的网页请求不跳，
                                       照旧拿 Worker 的 CORS 头）
```

- `https://dl.chimneys.ai/market/index.json`（后备 `https://go.chimneys.ai/market/index.json`）：**格式 1**，必须通过 DSH 官方校验器（`@deepseek-ai/dsh-plugin-market-index`）。DSH 网页版、dsh-TUI 也能直接添加这个地址。每个插件**只列锁定的那一个版本**；顶层 `metadata.categories` 声明使用到的 10 大双语分类，`metadata.labels` 声明使用到的 18 个受控双语标签，插件条目 `metadata` 携带 `category`、`labels`（来自 `tags`）、`keywords` 与 `platforms.ohos`。
- `https://dl.chimneys.ai/market/dsh-go.json`（后备 `https://go.chimneys.ai/market/dsh-go.json`）：格式 1 装不下的 DSH Go 扩展字段，App 用，保持 `schema: 1` 与原有 7 项 `risk.flags` 白名单以确保对已发布客户端向后兼容。
- `https://dl.chimneys.ai/market/stats.json`（后备 `https://go.chimneys.ai/market/stats.json`）：同一 10 分钟 Cron 由 `MarketStats` SQLite DO 导出的互动热度静态快照（`schema: 1`、`Cache-Control: public, max-age=300`、CORS `*`、ETag / 304），汇总插件与创意工坊作品的安装数、点赞数、14 天趋势分、口碑短签计数及工坊作者鲸屿编号，详述见 §7。
- 两个目录文件在 CDN 上各自缓存，目录变化后的 5 分钟内可能拿到新旧不配套的一对：App 照常显示（版本对不上的 sidecar 条目不用），但不存下来，下次再取（§6）。`stats.json` 独立异步加载，缺失或失败时静默降级，不阻塞目录展示。
- **向后兼容约束**：所有语言键必须全小写（`zh`/`en`）；分类 id 与英文标题避开旧版客户端判定网页专用插件的词（`ui`/`theme`/`skin`/`panel`/`client`/`appearance`）；官方受控标签不使用 `featured`（避免旧版客户端误显示为第三方推荐）。

```jsonc
// dsh-go.json
{
  "schema": 1,
  "generatedAt": "2026-12-09T12:00:00Z",
  "plugins": {
    "@ccch1mneyyy/dsh-media": {
      "version": "0.3.1",              // 与 index.json 里锁定的版本一致
      "tier": "official",              // official | community
      "title": { "zh": "生图生视频", "en": "Images & video" },
      "summary": { "zh": "…", "en": "…" },
      "screenshots": ["https://…"],     // https，最多 4 张
      "dshGo": {
        "adapted": true,               // 用了 DSH Go 原生协议（卡片、表单、设置页等）
        "minApp": "1.0.3",             // 低于这个版本的 App 只显示，不让装
        "features": ["native-cards", "settings-page", "media"]
      },
      "risk": {
        "level": "low",                // low | medium | high，CI 按下面的规则算
        "flags": ["network"]           // 见 §5
      },
      "integrity": "sha512-…",         // npm dist.integrity，装前核对
      "checkedAt": "2026-12-09T11:58:00Z",
      "blockedVersions": []            // 下架的版本：已装的用户会看到警告
    }
  }
}
```

## 4. 市场仓库与提交流程（GitHub，自动上架）

公开仓库 `ccch1mneyyy/dsh-go-market`：

```
plugins/<包名，@scope__name 形式>.json   每个插件一个文件（作者提交的）
schema/plugin.schema.json                 作者条目 Schema（与分类/标签单一事实源对齐）
scripts/check.mjs                         自动检查（支持单文件本地预检）
scripts/build.mjs                         生成 index.json + dsh-go.json + audit.json
.github/workflows/check.yml               PR 上跑检查，全过就自动合并
.github/workflows/publish.yml             定时/合并后生成并发布到 GitHub Pages
.github/workflows/watch.yml               每天查一次已上架包的新版本，自动开 PR
```

作者提交的条目：

```jsonc
{
  "name": "@someone/dsh-weather",
  "version": "1.2.0",
  "title": { "zh": "天气", "en": "Weather" },
  "summary": { "zh": "…", "en": "…" },
  "category": "tools",
  "tags": ["web-search", "android"],     // 可选，建议 1–4 个受控标签，导出到 format-1 metadata.labels
  "keywords": ["weather", "天气预报"],    // 可选，最多 8 个搜索词
  "screenshots": [],
  "homepage": "https://github.com/…"
}
```

### 分类与标签体系

- **10 个一级分类（`category`，单选必填）**：`usage`（用量与费用）、`memory`（记忆与上下文）、`models`（模型与渠道）、`media`（媒体与语音）、`search`（搜索与知识）、`productivity`（效率与写作）、`communication`（消息与互联）、`tools`（系统与开发工具）、`fun`（游戏与趣味）、`other`（其他）。
- **18 个受控二级标签（`tags`，可选，最多 4 个）**：`quota`（余额与额度）、`context`（上下文管理）、`long-memory`（长期记忆）、`provider`（模型渠道）、`web-search`（联网搜索）、`image`（图像与视觉）、`video`（视频）、`voice`（语音）、`mcp`（MCP）、`preset`（预设与提示词）、`import`（导入与迁移）、`im`（即时通讯）、`remote`（远程与跨端）、`android`（手机增强）、`desktop`（桌面端）、`dev`（开发与调试）、`research`（科研与文档）、`game`（游戏与二游）。
- **搜索关键词（`keywords`，可选）**：最多 8 个去重非空短词。

### 提交流程与生效时间线

1. 作者在本地先跑单文件预检 `node scripts/check.mjs plugins/<文件名>.json`，确认结构、许可、npm 版本与扫描结果正常。
2. 提 PR → `check.yml` 跑检查 → 全过且只改了一个 `plugins/*.json` → 自动 squash 合并。`tier: official` 只能由维护者在 `policy.json` 设置，社区 PR 带这个字段直接不过。作者升级就是改版本号再提 PR，同样自动。
3. 合并后等待 GitHub Pages 定时构建发布（约 10 分钟）→ Cloudflare Worker Cron 校验并刷新 `dl.chimneys.ai/market/` 与 `go.chimneys.ai/market/`（约 10 分钟，CDN `max-age=300`）→ App 本地缓存 6 小时（下拉刷新立即重新验证）。

## 5. 自动检查与风险标记

**挡住（不合并）**：npm 上没有这个精确版本；没有许可证或不是 OSI 许可；格式 1 校验不过；包大于 50 MB；npm 安全公告里有高危；作者冒用 `tier: official`。

**放行但标风险**（`risk.flags`，App 里给用户看；完整文件路径证据见 `https://ccch1mneyyy.github.io/dsh-go-market/audit.json`）：

| flag | 怎么判断 | 级别 |
|---|---|---|
| `install-scripts` | `package.json` 有 preinstall / install / postinstall | high |
| `native-code` | 包里有 `.node`、`binding.gyp`、预编译二进制 | high |
| `shell` | 源码里调用 child_process / 执行命令 | medium |
| `network` | 源码里有网络请求（fetch、http、ws） | low |
| `filesystem` | 写工作区以外的路径 | medium |
| `obfuscated` | 压缩混淆的大文件，难以审阅 | medium |
| `not-adapted` | 没有 DSH Go 原生协议声明 | low（保留在「DSH Go 市场」的「全部」范围，不进入「适配 DSH Go」筛选） |

`risk.level` 取所有 flag 里最高的那个。判断是启发式的，文档和 App 里都这么说明：「自动检查发现的特征，不代表插件有恶意」。

## 6. App 侧

- **解耦双视图**：市场页顶部切换**DSH Go 市场**（默认）与**社区目录**。两个视图独立维护分类、标签等筛选状态，共用搜索框，互不阻塞加载。
  - **DSH Go 市场**：展示官方索引收录的全部条目，提供范围芯片（全部 / 官方 / 适配 DSH Go）、分类芯片与标签芯片筛选，底部保留「提交插件」入口（打开市场仓库提交说明）。
  - **社区目录**：展示当前第三方源并与官方索引合并，顶部展示数据源切换与动态归属说明；支持搜索、分类与标签筛选（自动过滤第三方源中的 `stars-*` 数值桶及 `npm`/`git` 等噪声标签），加载失败时提供「重试」与「切换数据源」。
- **读官方索引**（`app/lib/state/plugins/plugin_market.dart`）：先 `https://dl.chimneys.ai/market/`，不行再 `https://go.chimneys.ai/market/`。最近一份读得通且每个插件都有锁定版本 listing 的目录，连同两个文件的 ETag 存在手机上（SharedPreferences `market.official`）：6 小时内直接用；过了 6 小时带 `If-None-Match` 重新验证（304 续期）；下拉刷新和「重试」总是重新验证；两个地址都连不上时回退本地缓存（不论多旧）。手机上没有时，404 视为空市场，其余报错误。
- **读第三方社区源**：默认读 **DSH Market Pro**（按主地址 → Fastly jsDelivr → cdn jsDelivr → `bruc3van.com` 顺序回退），可一键切换至 **dshfind**，选择持久化在 SharedPreferences。因第三方目录体积达 4.6–6.3 MiB，**不写入 SharedPreferences**，改为存放在应用支持目录的独立 JSON + ETag 元数据文件中，同样支持 6 小时新鲜度、`If-None-Match` 304 与离线兜底；下拉刷新同时触发官方与社区源重新验证且互不阻塞。
- **读互动热度快照**（`app/lib/state/market_stats.dart`）：`marketStatsProvider` 优先读 `https://dl.chimneys.ai/market/stats.json`，回退 `https://go.chimneys.ai/market/stats.json`。快照轻量缓存在 SharedPreferences（`market.stats.v1`，上限 2 MiB）：10 分钟内直接复用，过期后带 `If-None-Match` 304 续期，双源失败回退本地旧副本或静默降级为 `MarketStatsSnapshot.empty`，不阻塞市场渲染。
- **4 种排序（加默认共 5 项）**：两个视图顶栏均集成 `MarketSortBar`（`app/lib/ui/plugins/engagement_widgets.dart`），除**默认**外支持按**热门**（14 天指数衰减趋势分 `t` → 点赞数 `l` → 安装数 `d`）、**最多安装**、**最多赞**、**最新**（最新版本号发布时间降序）稳定排序（`sortByEngagement`），同分回退原顺序。社区精选页同样结合 `stats.json` 按**热门**重排或补充热门榜单。
- **搜索索引**：`MarketEntry` 搜索覆盖包名、双语标题与简介、作者、`keywords`、分类双语名、标签双语名/id 以及 `dshGo.features`。
- **卡片**：分级标记（官方 / 适配 DSH Go）、风险标签（low 不显示，medium 黄色，high 红色）、通用推荐标记、精简上下文信息（分类或 Git 来源提示），以及非零时展示的 `EngagementInlineRow`（累计安装量与点赞数，冷启动 0 值自动隐藏）。
- **详情页**：顶栏右侧集成免登录 `EngagementLikeButton`（带触感与红心高亮，乐观更新并在服务端响应后校准，失败回滚，429 轻提示）；指标区优先显示累计安装量，并展示截图、双语介绍、**标签（`labels`）**、**原生适配能力（`dshGo.features`：原生入口 / 原生卡片 / 媒体生成 / 原生设置页）**、风险逐条解释、中部 `EngagementReactionsSection`（**大家怎么看** 6 枚双语口碑短签，最多选 2 枚）、版本与来源链接；Git 仓库来源条目明确标示 GitHub 来源并提示安装需连接 GitHub。
- **安装与更新**：装到当前主机，官方条目使用索引锁定版本（`name@version`），装前核对 integrity；medium / high 先弹确认，列出风险。已装官方条目有新版时显示「有更新」，命中 `blockedVersions` 时显示警告和卸载入口。安装成功后以 fire-and-forget 调用 `reportInstall(pluginStatsTarget(name))` 上报去重安装数（遵守「发送匿名使用统计」开关，异常静默不阻断安装流程）。
- **社区页与深链**：社区精选插件兼容官方索引与当前社区源并动态显示来源署名；插件分享链接 `https://go.chimneys.ai/p/<包名>` 优先匹配官方目录再回退社区源。
- **生图生视频**：当前主机没装媒体插件、但官方索引里有时，「生成」入口照常显示，点开是「在此主机上安装」（`MediaPluginState.installable`），不再整个隐藏。

### 安装校验边界（App 实现）

App 在删除旧版本或开始安装之前，通过现有 `ShareNet.npmFacts` 读取精确版本的 `dist.integrity`（npm 官方注册表优先，npmmirror 后备），与 sidecar 比较。已提供 integrity 的条目遇到不一致或暂时查不到时会停止安装；取消、切换主机也不会继续开始安装。

这只能核对**注册表的版本元数据**。现有 `pluginManager/inspect`、`installBundle` 参数和返回值都不支持传递预期 integrity 或回报实际下载包的摘要；主机端 pnpm 依据其使用的注册表验证 tarball，App 不能证明那份 tarball 与市场检查过的包一致。要闭合端到端校验，需要宿主安装 API 接受并强制校验预期 integrity。sidecar 缺失、损坏或版本不匹配时不显示其检查标记；这些条目使用原有安装路径，不声称完成市场校验。

插件分享沿用已有 `dshgo://` scheme：网页把 `https://go.chimneys.ai/p/<编码包名>` 通过 `dshgo://` 交接给 App 打开详情（同时兼容旧版客户端所识别的 `dshgo://` 历史主机名）。App 内打开同路径 HTTPS 链接也可解析；Android 系统直接接管 HTTPS 仍取决于后端的 App Links 验证配置。`/p/<包名>` 落地页（`services/share-worker/src/market.ts`）通过 `loadCachedMarketStats(env)`（isolate 内存 5 分钟 TTL 读公开桶 `market/stats.json`）在累计安装数或点赞数大于 0 时优雅展示热度徽章；无统计或读取失败时不阻塞页面，也不渲染空项。

## 7. 互动统计、免登录点赞与口碑短签（MarketStats）

为避免引入账号体系或第三方评论系统，插件市场与创意工坊共用同一套轻量互动底座（`services/share-worker/src/market-stats.ts` + `app/lib/state/market_stats.dart`）。

### Durable Object 与表结构

- **绑定与迁移**：`MARKET_STATS`（`class_name: "MarketStats"`，`wrangler.jsonc` migration `v6`，SQLite-backed DO，全局单实例名 `global`），配合独立限流器 `MARKET_STATS_LIMIT`（`namespace_id: "42006"`，每 IP 30 次 / 60s）。
- **目标键（`target`）**：插件为 `plugin:<pkg>`，创意工坊为 `workshop:<kind>/<id>`（`kind` 限 `pet | companion | theme`）。总追踪条目硬上限 `MAX_ITEMS = 10,000`，触顶后对新 target 返回 `503 / capacity_exceeded`。
- **SQLite 表（7 张业务表 + `meta`）**：
  - `item_counters(item_key, downloads, likes, updated_at)`：累计安装数与当前赞数。
  - `item_installs(item_key, device_hash, day)`：按设备哈希对单作品去重计次。
  - `item_likes(item_key, voter_hash, day)`：幂等点赞状态。
  - `item_reactions(item_key, voter_hash, tag)` 与 `item_reaction_counts(item_key, tag, count)`：口碑短签明细与聚合计数。
  - `item_daily(item_key, day, downloads, likes_delta)`：近 30 天按日增量（用于计算 14 天趋势分）。
  - `ip_guard(day, ip_hash, scope, count)`：按日单 IP 防刷计数。
  - `meta(key, value)`：记录修订号 `rev` 与上次发布签名 `published_sig`。
- **自动清理**：首次写入后设置午夜 Alarm（`nextDayStart`），到期删除 `< today` 的 `ip_guard` 行及超过 30 天的 `item_daily` 行。

### Ed25519 免登录身份与隐私边界

- **设备密钥隔离**：App 首次互动时在系统安全存储（`AppSecureStorage`）的独立槽位 `market.voter.identity.v1` 自动生成 Ed25519 密钥对（与飞鱼社交 `companion.social.identity.v1` 完全隔离），无需登录任何账号。
- **请求验签**：所有 `/api/market/v1/*` 请求携带 `X-Market-Key`（32B 无填充 base64url 公钥）、`X-Market-Time`（Unix 秒，允许 ±300s 偏差，超窗返回 `401 / stale_request`）、`X-Market-Sig`（64B 无填充 base64url 签名），对 `dsh.market.req.v1\n${METHOD}\n${PATH}\n${TIME}\n${BODY_SHA256_HEX}` 验签；写请求体上限 2048 字节。
- **不落盘原始公钥与 IP**：Worker 使用秘密环境变量 `USAGE_SECRET` 做 HMAC-SHA256 截断 16 字节十六进制哈希（设备安装 `mi`、投票者 `ml`、按日 IP `mip`、工坊被动下载 `mpd`）。缺少 `USAGE_SECRET` 或 `MARKET_STATS` 时失败关闭，返回 `503 / stats_unavailable`。

### 写/查 API 与单 IP 防刷配额

| 端点（`https://go.chimneys.ai`） | 请求 / 响应 | 单 IP 日配额（UTC 日） |
|---|---|---|
| `POST /api/market/v1/install` | `{target}` → `{target, downloads, likes, counted}`（同设备同作品重复上报幂等 `counted: false`） | 总计 ≤ 100 / 单作品 ≤ 5 |
| `PUT /api/market/v1/like` | `{target, liked}` → `{target, liked, downloads, likes}`（幂等切换） | 点赞总计 ≤ 60 / 单作品 ≤ 3；**取消赞不扣配额** |
| `PUT /api/market/v1/reactions` | `{target, tags}`（0..2 枚去重白名单短签）→ `{target, tags, reactions}` | 新增短签总计 ≤ 120 / 单作品 ≤ 6；**移除/清空不扣配额** |
| `GET /api/market/v1/me` | 无正文 → `{likes: string[], reactions: Record<string, string[]>}`（低频按需同步，本地镜像存 `market.engagement.me.v1`） | 仅受入口突发限流约束 |

### 6 枚口碑短签白名单

插件市场与创意工坊共享同一服务端白名单，每人每作品最多选 2 枚（点选第 3 枚时轻提示上限），界面按场景调整优先排序：

| ID | 中文 | English |
|---|---|---|
| `stable` | 稳定省心 | Reliable |
| `adapted` | 适配极佳 | Well adapted |
| `useful` | 实用高效 | Useful |
| `cute` | 颜值在线 | Great look |
| `polished` | 细节精致 | Polished |
| `fun` | 好玩有趣 | Fun |

- 插件详情顺序：`stable, adapted, useful, polished, fun, cute`。
- 创意工坊详情顺序：`cute, polished, fun, adapted, stable, useful`。

### 静态快照发布（`dl.chimneys.ai/market/stats.json`）

- 10 分钟 Cron（`wrangler.jsonc` `*/10 * * * *`）并行执行 `publishMarketStats(env)`：读取近 14 天 `item_daily` 计算指数衰减趋势分 `t = round(Σ (downloads + max(0, likes_delta) × 3) × e^(-0.15 × ageDays))`，并合并工坊创作者鲸屿顺号 `is`（见 [workshop-worker.md](workshop-worker.md)）。
- 导出前做脏检查：签名 `rev:today:workshopRev:islandCount` 未变且 R2 `market/stats.json` 已存在时直接跳过写入；变化时以 `Cache-Control: public, max-age=300` 写入公开桶 `DL`（`dl.chimneys.ai/market/stats.json`）。Worker 的 `GET|HEAD /market/stats.json` 提供带 CORS `*` 与强 ETag / 304 的后备读取（R2 缺失时降级直出 DO 快照）。

```jsonc
// https://dl.chimneys.ai/market/stats.json (schema 1)
{
  "schema": 1,
  "generatedAt": "2026-12-10T12:00:00.000Z",
  "plugins": {
    "@ccch1mneyyy/dsh-media": { "d": 420, "l": 58, "t": 96, "r": { "useful": 24, "adapted": 19 } }
  },
  "workshop": {
    "pet/sample": { "d": 180, "l": 31, "t": 44, "r": { "cute": 18 }, "is": 42 }
  }
}
```

## 8. 分工

| 部分 | 谁做 |
|---|---|
| `@ccch1mneyyy/dsh-media`：补视频生成、编辑图片、国内服务商，整理发包 | Pro（后端） |
| 市场仓库、检查与生成脚本、GitHub Actions、Worker 的 `/market/*`、`/p/<包名>` 和写 `dl` 的 Cron | Pro（后端） |
| App 市场页、风险展示、安装与更新、媒体入口 | Claude（前端） |
| npm 组织 `dsh-go` 和发包令牌、市场仓库的创建 | owner |
