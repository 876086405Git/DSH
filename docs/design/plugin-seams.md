# 插件接缝、网页岛与插件市场

职责：定义第三方网页插件接入原生 UI 的座位规划（原生适配器优先、网页岛兜底）、声明式界面自定义（`ui.json`）及插件市场索引与风险标记契约。原生插件传输协议与视图格式另见 [native-plugins-protocol.md](native-plugins-protocol.md)、[native-plugins-views.md](native-plugins-views.md)；插件配置页见 [plugin-config.md](plugin-config.md)。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 座位规划与 slot 目录 | `app/lib/plugins/seams/`（`seams.dart`, `seat_planner.dart`, `slot_catalog.dart`, `seat_state.dart`） |
| 网页岛与预算控制 | `app/lib/ui/plugins/islands/`、`app/lib/ui/plugins/seats/`、`app/assets/islands/island.{js,css}` |
| 原生插件宿主与视图 | `app/lib/plugins/native/`、`app/lib/ui/plugins/native/`、`app/lib/ui/chat/dsh_ui/` |
| 声明式自定义 `ui.json` | `app/lib/ui_config/` |
| 插件市场客户端与 Worker | `app/lib/state/plugins/plugin_market.dart`、`app/lib/ui/plugins/market_tab.dart`、`services/share-worker/src/market.ts` |
| Bridge 与路由守卫 | `runtime/bridge/dsh-go-bridge/lib/client.js`、`packages/dsh_client/lib/src/client_inventory_api.dart`、WebServer 原生准入（`runtime/patches/dsh-host-webserver.diff`）与桥接守卫兜底（`runtime/bridge/dsh-go-bridge/lib/index.js`） |

## 1. 三条集成路径与座位规划

1. **零 App 代码原生**：命令、技能、Config schema、工具、`dsh-ui` 围栏（含 `@changfenhuang/dsh-genui` 方言识别）与 `presentationMeta` 自动渲染在斜杠菜单、设置表单与工具卡中。
2. **原生插件协议（`dshGo`）**：插件在 `package.json` 声明贡献，App 用声明式原生组件渲染（输入框胶囊 `composer.actions`、加号面板工具 `composer.tools`、消息菜单 `message.actions`、对话操作 `session.actions`、状态条 `composer.strip`、回合尾注 `turn.note`、对话详情/全部功能/聊天页及插件详情页 `placement: "plugin"` 面板、声音/字幕/文件能力；NA v1.5 扩展至设置项 `settings.items`、聊天顶栏 `chat.header.actions`、空态卡片 `emptyState.starters`、快捷面板 `quickPanel.entries`、侧栏快捷与会话徽章 `drawer.shortcuts` / `drawer.sessionBadge`、概览卡 `overview.cards`、文件/Diff/产物/终端动作、斜杠命令 `composer.commands`、`@` 提及 `composer.mentions`、自定义代码块围栏 `message.fences`、可折叠停靠栏 `composer.docks`、声明式主题 `themes`、离线画布 `canvases`，并支持插槽级 `backends` 多后端过滤、生命周期钩子与私有 KV 存储）。本机随运行时提供桥；SSH 需远端安装兼容桥且桥的 HTTP 路由经隧道可达，实时流另需 WebSocket 路由可达。Relay 当前没有这些桥通道，桥的 JSON 请求、实时流和 asset 图片不可达；工具卡仍随对话记录显示。
3. **网页 slot 接缝**：`seat_planner.dart` 按序回落——**原生适配器 → 网页岛（WebView 加载官方网页版，经 `<div data-slot="KEY">` 仅露出目标 slot）→ 「在网页版打开」→ 隐藏**。
   - **岛预算不变量**：单岛即一套完整官方 Web 客户端（~百 MB 级），严禁“每条消息一个岛”；仅支持整页、面板、浮层三种形态，同屏最多 1–2 个。
   - **网页占用归属**：优先读取宿主公开的 slot entry `module` 包名，晚加载的桥也能区分导出名称相同的插件。旧宿主没有该字段时保留注册时归属记录与唯一名称回退；无法区分的条目仍上报未知归属。
   - **多 slot 归位**：对话级视图（`conversation.view`、`sidebar.right.pane.tab` 等）收口到对话详情「插件」页签；聊天页 7 个输入/消息附加 slot 汇总至聊天页「插件」弹层；替换类高风险 slot（`replaceRisk: shadows-shipped-ui`）不覆写原生核心页面，未接线 slot 在插件详情如实提示「在网页版打开」。
   - **安全前置**：启用网页岛前，inventory 的 `routeGuard` 必须测得为 true；新版宿主使用 WebServer 原生路由认证，旧宿主使用补丁或桥的路由守卫，阻断本机其他 App 无鉴权调用插件路由；Relay 中转主机无 HTTP 通道，不启网页岛。
   - **审美边界**：插件只提供意图（结构、语义色调、`accent: "app"` 与白名单图标名），几何尺寸、边距与动效归 App 统一控制。

插槽目录按 DSH `0.3.0-rc.2` 官方 client runner 的 151 项声明记录 kind、scope 与替换风险，另加 App 自有的 `dsh-go.panel`。相较 `0.2.2-rc.1` 新增 43 项（含 `0.3.0-rc.2` 新增的 `plugins.item.control`）、删除 `settings.plugins.tab`，无已确认的重命名；删除项仍由兼容查询保留，供旧远程主机实际报告占用时使用，不计入当前官方目录。目录只描述声明，不能替代宿主当前的注册状态或 bridge 的占用报告。

`hoc` 表示可包裹宿主内容的组件；`conversation.chat.markdown.fence`、`conversation.hero.frame`、`sidebar.session.action` 的 `wraps-owner-content` 风险单独记录，不混成普通 list 或无风险项。新增插槽沿用未接线项的网页版入口策略，不增加原生座位或网页岛。`plugins.row.config` 与 `conversation.chat.commandview` 的官方风险变为 `shadows-shipped-ui`；前者保留既有插件行配置座位，风险标记不封闭其开放 key 域。`conversation.chat.user-actions` 与 `conversation.chat.selection-actions` 沿用 `SeatPolicy.message`（无网页岛）。

**官方插槽与 NA v1.5 原生去重**：`slot_catalog.dart` 的 `nativeCoveredSlots` 登记可由 NA v1.5 原生接缝直接覆盖的官方列表槽（设置项、顶栏、输入框/停靠栏、空态、侧栏/会话徽章、概览卡、文件/Diff 动作、消息操作/尾注、插件详情页），严禁覆盖 `SeatPolicy.never`、`wraps-owner-content` HOC 与 `plugins.item.control`。当同一插件已启用对应原生接缝时，`seat_planner.dart` 与 `plugin_web_places.dart` 通过 `SeatInventory.isSlotCoveredNatively` 抑制其重复的网页座位与「网页版界面」入口；用户关掉对应原生开关或通过 `ui.json` 显式指定 `island`/`web` 时恢复网页回退。

## 2. 声明式自定义（`$DSH_HOME/dsh-go/ui.json`）

- 只允许声明（显隐、排序、快捷项等），**不可执行任意代码**；配合内置技能 `dsh-go-ui` 供用户通过自然语言微调原生界面。

## 3. 插件市场（解耦双视图、分类/标签与互动统计）

- **解耦双视图**：**DSH Go 市场**（默认，`officialMarketProvider`，支持全部 / 官方 / 适配 DSH Go 筛选）与 **社区目录**（默认 **DSH Market Pro** `https://dsh-market-pro.com/index.json` + jsDelivr 镜像回退，页内一键切 **dshfind** `https://api.dshfind.com/market/dsh-index.json`）；两视图独立加载、互不阻塞，同名包命中官方索引时沿用官方标记、锁定版本与风险标志。
- **官方索引地址与同步**：GitHub Pages 生成 `index.json`（format-1）、`dsh-go.json`（sidecar schema 1）与 `audit.json`；Worker Cron 每 10 分钟校验同步至公开桶 `dl.chimneys.ai/market/`（Worker 后备 `go.chimneys.ai/market/`）。
- **分类/标签与互动统计**：10 个受控分类 + 18 个推荐标签规范；`MarketStats` SQLite DO（`app/lib/state/market_stats.dart`、`app/lib/ui/plugins/engagement_widgets.dart`）提供免登录点赞、口碑短签、匿名去重安装计数与 4 种排序（默认/热门/最多安装/最多赞）。
- **风控与平台限制**：自动检查产生的风险标志（`flag`）在卡片与详情中显式展示，含发送前拦截钩子 `before-send`（medium）与离线画布 `canvas`（low），并对离线画布静态目录强制文件/体积配额及 `.html`/`.js` 外链与 `eval` 扫描；同时标注 `native-canvas` / `native-theme` / `native-hooks` 等原生适配特性。社区目录非官方审查源。鸿蒙本机拒绝 pnpm 安装/更新/卸载（见 `docs/design/harmonyos/runtime-architecture.md`）。

## 最小验证命令

```bash
(cd app && flutter test test/plugins/ test/chat/dsh_ui/)
(cd packages/dsh_client && dart test test/dsh_go_api_test.dart test/dsh_go_capabilities_test.dart)
node --test runtime/tests/native-*.test.mjs
```
