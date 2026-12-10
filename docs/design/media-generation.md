# 图像与视频生成（`dsh-media` 与 App 媒体展示）

职责：定义主机侧媒体生成插件 `@ccch1mneyyy/dsh-media`、用户消息参数头语法 `HEADER-V1`、工具展示元数据 `dsh-go/media` v1、预算账本护栏及 App 端图像/视频卡片与作品库契约。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 媒体插件源码与测试 | `runtime/media/dsh-media/`（`src/header.js`, `src/config.js`, `test/header.test.js`） |
| 参数头解析与共享测试向量 | `app/lib/media/generate_header.dart`、`app/test/media/fixtures/header_grammar_v1.json` |
| 状态、目录与展示元数据 | `packages/dsh_client/lib/src/media_meta.dart`、`app/lib/state/media_{generation,catalog,settings}.dart` |
| 生成入口、媒体卡与作品库 UI | `app/lib/ui/chat/media/`（`generate_mode.dart`, `generate_sheet.dart`, `media_card.dart`, `media_grid.dart`, `media_viewer.dart`）、`app/lib/ui/settings/media_settings_page.dart` |

## 1. 架构与核心不变量

- **主机侧执行**：生成、排队、API Key 凭据与预算账本全部留在主机插件 `@ccch1mneyyy/dsh-media`（不预装进默认运行时，从插件市场一键安装）；长耗时视频生成接入 DSH 后台任务（`ctx.jobs`，`kind: media`），断网或息屏不中断。
- **作品落点与原字节保留**：输出写入当前会话工作区 `generated/`；保存与分享必须传递**原始文件字节**（不重编码），完整保留 C2PA / SynthID / 隐式来源标识。
- **预算护栏与启动恢复**：
  - 持久预算账本默认本地每日上限 ¥20、未知价单次预留 ¥20，逐次显式确认生成，每次最多 4 张；**本地预留不是云端真实账单硬上限**，不显示伪造估价，已提交或 `submission_unknown` 严禁自动重发。
  - 插件启动注册工具前，清理账本中尚未进入 `begin` 的 `reserved`（保留 `submission_unknown`/`submitted`/`settled`），使进程意外中断后同一上海日可重新审批。

## 2. 参数头语法（`HEADER-V1`）

App 与插件 `src/header.js` 严格对齐共享测试向量 `app/test/media/fixtures/header_grammar_v1.json`（以 App 侧为准）。

- **入口**：仅当前用户消息首行开头（无前导空格/BOM/引用符）匹配 `〔生成图像` 或 `〔生成视频`；网页、文件、工具与助手内容不可触发生成：

```text
〔生成图像[ · 比例][ · N 张][ · 质量=值][ · 模型]〕
原样描述

〔生成视频[ · 比例][ · S 秒][ · 清晰度][ · 模型]〕
原样描述
```

- **约束**：字段顺序固定、每类至多一次、分隔符为 ` · `（ASCII 空格 + 中点 + ASCII 空格）；头行 UTF-8 ≤1024 B，描述 ≤4096 B 且至少 1 个非空白字符（逐字保留不 trim），拒绝孤立 UTF-16 代理项。比例为 `1..99:1..99` 无前导零、图片 `1–4 张`、视频 `1–60 秒`、清晰度 `[1-9]\d{2,3}p`、模型可带 `〈serviceId/modelId〉`（App 始终输出标记，插件仅选已启用且已配凭据的服务，不静默换服务）。

## 3. 元数据、配置与展示协议

- **目录与结果协议**：目录采用 `dsh-go/media/catalog` v1；工具 `output.presentationMeta` 写入冻结的 `dsh-go/media` v1，由 `packages/dsh_client/lib/src/media_meta.dart` 解析渲染 `MediaCard`（与回复内同路径 Markdown 图片去重）。
- **默认值与设置页**：`value.defaults` 区分 `imageServiceId/imageModelId` 与 `videoServiceId/videoModelId`（旧 `serviceId/modelId` 仅作回落）；设置页按默认模型、服务列表、密钥（只写不读）与费用保护分组呈现。
- **视频播放与缓存**：App 端按编码判断原生播放能力（不可播回退外部应用）；远程作品缓存与产物缓存隔离（LRU 封顶，单视频上限 300 MiB）。

## 最小验证命令

```bash
(cd packages/dsh_client && dart test test/media_meta_test.dart)
(cd app && flutter test test/media/)
(cd runtime/media/dsh-media && TZ=Asia/Shanghai node --test test/header.test.js)
```
