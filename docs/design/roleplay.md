# 酒馆（SillyTavern 兼容层与 Agent 增强层）

职责：定义手机端本地独立运行的酒馆引擎（`packages/dsh_tavern`）与原生画布 UI（`app/lib/tavern/`、`app/lib/ui/tavern/`），涵盖 SillyTavern（ST）全链路兼容、规则层驱动的状态/导演/群像/记忆增强及前端卡隔离渲染。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| 纯 Dart 核心引擎 | `packages/dsh_tavern/lib/`（角色卡、世界书、预设、宏、正则、MVU、分支树、SQLite） |
| 差分对拍工具 | `packages/dsh_tavern/tool/st_differential/` |
| App 业务与存储适配 | `app/lib/tavern/`（画布控制器、脚本桥、书架、岛屿、Live2D、斜杠命令、快速回复） |
| 酒馆页面与组件 | `app/lib/ui/tavern/`（首页、聊天画布、舞台面板、角色/世界书/预设/正则编辑器、分支树） |

## 1. 核心架构不变量

- **全本地无引擎依赖**：整个酒馆在手机本地纯 Dart + SQLite 运行，仅需模型 API Key（仅做卡助手需抓网页/改批量文件时可选借主机）。
- **两层可切换**：
  - **经典兼容层**：按 SillyTavern（AGPL-3.0，来源见 `THIRD_PARTY_NOTICES.md`）语义逐字对齐 Chat Completion 提示词组装、世界书、宏、正则与显示流水线（不做文本补全/instruct）。默认直接启用卡内正则与脚本，安全限制做成默认关开关。
  - **Agent 增强层**（按对话开关，数据写进卡的 `extensions.dshgo`，导出回 ST 自动降级为普通文本）：**事实归规则层，文字归模型**——数值、背包、骰子、群像视角真相全由确定性代码校验，模型只讲故事。
- **一回合只等一次主模型**：回合内表现标记（表情/场景/内嵌组件）边流边生效；状态变更与掷骰走工具校验；导演提示、状态整理、前情提要与记忆书更新全放在用户阅读/输入时的后台回合后异步执行，不增加首字等待。
- **兼容与伙伴互通**：任何角色卡均可请进伙伴小屋（优先用 `extensions.dshgo.live2d`，无则回退默认角色）。

## 2. 数据与格式契约

- **资料库文件**：`characters/<id>/`（V3 `card.json`、PNG `ccv3`+降级 `chara` 双写、CHARX zip 及 `icon`/`background`/`emotion`/`user_icon` 资源）、`lorebooks/`、`presets/`、`regex/global.json`、`personas/`、`quickreplies/`；支持 ST `.jsonl` 双向导入导出。
- **对话 SQLite**：树状消息节点（支持分支与书签）、角色/群绑定的世界书/预设/作者注释、对话变量（原生兼容 MVU 协议）与规则校验后的结构化状态快照。
- **界面与前端卡渲染**：单画布承载对话，HTML/酒馆助手前端块运行在受控隔离岛内（懒加载、滚出视口即卸载释放内存）；组件分两类——跟消息走的（信件、物品、线索、剧中手机、插图、小游戏）嵌在画布内，跟对话走的（建议回复、状态、背包、地图、分支树）归外壳/舞台面板。

## 最小验证命令

```bash
(cd packages/dsh_tavern && dart analyze && dart test)
(cd app && flutter test test/tavern/)
```
