# Android 手机操控（悬浮岛、技能学习、熄屏停止与特权通道）

职责：定义 Android 端手机操控的悬浮灵动岛、从执行记录中学习手机技能、熄屏/中断停止判定以及 Shizuku/Sui/root/自配对 ADB 特权通道的架构与不变量。手机运行时 `run` 计划解析的可执行 JSON 契约见 [phone-runtime.md](phone-runtime.md)（由 `PhonePlanParserTest.kt` 直接解析校验）。

## 核心入口路径

| 模块 | 路径 |
|---|---|
| Android 无障碍、悬浮岛、特权服务与核心 | `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/`（`a11y/ControlOverlay.kt`, `EdgeBeam.kt`, `OverlayPrefs.kt`, `OverlayScreen.kt`, `PhoneCore.kt`, `PhoneSkillDrafter.kt`） |
| Dart 通道、状态与页面 | `app/lib/phone/phone_channel.dart`、`app/lib/state/phone_{state,skills_state,thought}.dart`、`app/lib/ui/phone/` |
| 技能起草提示词与评测夹具 | `app/android/app/src/main/assets/phone/skill_draft.md`、`docs/phone-eval/` |

## 1. 悬浮控制岛（小球 · 胶囊 · 卡片）

- **三档形态与几何**：
  - **胶囊**：高 48dp，宽随两行文字自适应（`[120, min(屏宽-24, 400)]` 按 8dp 取整），默认顶部居中、距状态栏/导航栏/键盘/确认卡 ≥12dp；含应用图标、两行进度、暂停与返回键。
  - **卡片**（点胶囊文字展开）：同胶囊最大宽，屏幕上半部向下长、下半部向上长（头部原地不动），展示免确认状态、思考摘要、最近步骤、插话框与停止键；超高度时内容区滚动。
  - **小球**（直径 48dp + 四周 10dp 阴影）：顶部收起停中上，侧边贴边停靠且闲置 3s 后半藏出屏边，记住用户拖放侧与高度。
- **避让**：任何应用的键盘或底部确认卡弹出时，胶囊以 240ms 平移至其上方 12dp（不越过状态栏下 12dp），收起后归位。

## 2. 手机技能学习（`phone_skills_state.dart` / `PhoneSkillDrafter.kt`）

- **形态**：面向模型阅读的自然语言五节文档（入口 / 步骤 / 易错点 / 完成判据 / 交还时机，参数写作 `<参数>`），命名 `phone-<短名>`，**不是脆弱的步骤宏**（文字草稿与确定性回放骨架分离）。
- **生效生命周期**：默认开启学习，但**起草与生效分离**——任务结束在当前对话弹卡并在「手机技能 › 待确认」留存，用户手动收下后进「试用」，办成一次转「常用」，连续不灵自动停用并提示。
- **去重与脱敏**：起草时附带已有技能列表，同类任务生成更新 diff（原文变更则拒绝覆盖）；原生落盘前再次脱敏。任务需要手机工具时，上下文常驻最多 40 条匹配技能摘要，按需读全文。
- **归责边界**：仅读过技能并在目标 App 实际执行才计入技能成败；模型/网络/额度故障不归咎于技能。

## 3. 熄屏停止与状态沿判定

- **空闲不上报**：无手机任务运行时熄屏不触发停止上报。
- **原生标记 `interrupted`**：停止时由原生明确记录是否真正打断了活动任务。Dart 侧在观察到停止沿时的解析规则：
  - `interrupted` 为布尔 → 直接采用；
  - 字段缺失（旧版原生）→ 回退检查前后状态 `task.active`；
  - 字段非布尔 → 视作 `false`（不误取消）。
- **限制**：状态通道非事件队列，若整个停止保持期未被取样或已恢复，Dart 不补发停止沿；环境恢复后仅对新一轮开放。

## 4. 特权通道（不打扰虚拟屏）

支持五种显式通道选择（推荐仅作提示，必须用户选择才变更状态；虚拟屏仍需 Android 14 / API 34+）：

| `privileged.mode` | 兼容旧 `background.mode` | 适用条件与边界 |
|---|---|---|
| `off` | `off`（`ready: false`） | 关闭后台通道 |
| `shizuku` | `shizuku` | Shizuku 共享 API 存活且获授权（不仅判包名） |
| `sui` | `shizuku` | Magisk/KernelSU 的 Sui 模块提供共享 API，无需装 Shizuku App |
| `root` | 对应模式 | 显式准备或开启「保持 root 通道」；默认不自动 `su`，probe 校验 `uid=0` 与协议版本 |
| `adb` | 对应模式 | 无线调试自配对与 `adbd` 连接，启动同一特权服务 |

## 最小验证命令

```bash
(cd app && flutter test test/phone/)
# Android JVM 基准与解析单测（需 JDK + Android SDK）：
(cd app/android && ./gradlew :app:testDebugUnitTest --tests "io.github.ccch1mneyyy.dsh_app.phone.*")
```
