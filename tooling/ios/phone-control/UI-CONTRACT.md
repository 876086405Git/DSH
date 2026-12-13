# iOS 手机操控主线接入合同

定义 Flutter（`app/lib/phone/ios_phone_link.dart`、`app/lib/ui/phone/ios_phone_link_section.dart`）与 iOS 原生宿主（`app/ios/Runner/IOSPhoneLink.swift`、`IOSPhoneApproval`、`IOSPhoneScreen`、`IOSPhoneTaskConsent`）之间的设置通道、审批安全、画面复核与后端边界。原生 Rust/C ABI 见 [../phone-self-runner/README.md](../phone-self-runner/README.md)，Windows 配对指南见 [PAIRING-WINDOWS.md](PAIRING-WINDOWS.md)。

## 1. 通道与方法（`dsh/phone_link`）

- 设置页调用 `MethodChannel('dsh/phone_link')` 并监听 `EventChannel('dsh/phone_link/events')`（前台设置入口，禁注册为模型工具）。首屏调 `status`（直接返回 map），其余返回 `{ok, code, status}`。
- 一次仅允许一个设置操作（`operationPending` 期间禁用重复提交，保留取消）；切离 App 取消未回答的选择框。

| 方法 | 参数 | 行为与约束 |
|---|---|---|
| `status` | 无 | 只读；不返回私钥、原始文件名、配对标识或剪贴板正文 |
| `importPairing` | 无 | 原生先问「记住在这台手机上 / 只用这一次」，再 Files 选 `RpPairingFile`（≤ 64 KiB） |
| `migrateLegacyPairing` | 无 | 同上；迁移旧 `Documents/pairingFile.plist` 成功后删旧文件 |
| `clearPairing` | 无 | 前台执行；先失效当前连接并关闭开关，再清除 App 持有记录（不删外部原文件） |
| `setEnabled` / `setXCTestEnabled` | `{enabled}` | 独立持久化开关，默认 false；开启需前台原生确认 |
| `setAppBackend` | `{app, backend}` | `automatic`（删规则）/ `coredevice` / `xctest`，最多 512 条；`xctest` 需先开启增强 |
| `checkConnection` | 无 | 只读探活，不自动下载或挂载 DDI，不启屏幕/输入会话；设备已有可用 DDI 时同样上报 `checks.ddiMounted = true` |
| `downloadDDI` | 无 | 前台确认；不连 LocalDevVPN，按本机系统版本（或上次挂载所需变体）下载固定 SHA-256 镜像到缓存目录 |
| `mountDDI` | 无 | 前台确认；已有可用 DDI 时直接复用并上报 `ddiMounted = true`；否则校验缓存（缺失时下载）并个性化挂载，不抢占已有不兼容镜像 |
| `cancelPreparation` | 无 | 取消当前设置操作对应的 native owner |

## 2. 状态字段与连接语义

- 关键状态：`enabled`、`xctestEnabled`、`buildAvailable`（含 native 且 iOS 17+）、`defaultBackend`（固定 `coredevice`）、`appRoutes`、`pairing.{present, storage, code}`、`legacyPairingNeedsMigration`、`connection.{phase, stage, checks, capabilities, code, variant}`、`connected`、`lastCheck`、`ddiCache.{catalogId, downloading, verifiedThisProcess, cachedVariants, readyToMount}`、`operationPending`、`progress`、`clipboard`、`consent`。
- `connection.phase` ∈ `idle | starting | ready | stopping | failed | faulted`；`stage` 白名单：`pairing | tunnel | services | verifyingAssets | personalizing | uploading | mounting | refreshingServices`。
- `pairing.present` 与旧 `dsh/phone.bridgeListening` 仅表示存在性查询成功，**不等于配对内容可读或连接已就绪**；读取/校验失败报 `.setup` 且不自动转向 Mac runner。
- **停止与故障区分**：CoreDevice 停止等待 45 秒仅累计 App 活跃前台时间；清理未确认进入 `faulted`，同进程不启动第二后端抢占或重放；迟到清理确认只更新状态不复原失败调用。

## 3. 配对存储与 DDI

- 仅接收 Remote Pairing（`RpPairingFile`，非 Lockdown `UDID.plist`），在单后台 reader 校验 Ed25519 公私钥对应关系后规范化（取消后物理读取未返回前新导入报 `ERR_PHONE_BUSY`）。
- 「记住」存 Keychain（`kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`，禁同步）；「只用一次」先清旧 Keychain 项，仅留本进程 RAM。
- DDI catalog 来自第三方镜像仓库固定提交（UI 须如实标注非 Apple 站点），Swift 落盘与 native 读取各自核对字节长度与 SHA-256；iOS 27+ 且有 `CryptexInstall` 选 Cryptex，否则需 Personalized manifest 匹配设备。

## 4. 批准、隐私保护与生命周期不变量

- **严格准入链**：任务 owner / PiP 源准备 → 回前台 →（若 `clipboard.pendingRestore` 先走独立恢复确认）→ 30 分钟单调时钟任务资格（含睡眠，绑定 run/session）→ **每次调用单独点击原生允许按钮** → 切回目标后等待 ≥ 750 ms 且校验画面新鲜度 → 派发。
- **资格过期与拒批回收**：30 分钟资格到期（~1s 定时轮询连续单调时钟）或单次拒批时，主动拆掉闲置 CoreDevice 会话。
- **后台/切应用遮蔽（`IOSPhoneApproval`）**：监听 `willResignActive`、`didEnterBackground`、`protectedDataWillBeUnavailable` 与 Scene 失活事件，在 MainActor 同步清空标题、操作文本与截图预览（防切换器截屏泄漏），不自动取消或同意待审请求。
- **批准文本可见转义**：模型参数拒绝 C0/C1、双向控制、行/段分隔符、所有 `Cf` 及 `U+2800`/`U+3164`/`U+FFF9–FFFB`/`U+E0000–E007F`；确认框将完整原文包在 ASCII 引号内不截断，对不可见/默认可忽略/引号混淆字符转义为 `\uXXXX` 并折叠连续空白，实际执行保持原字节。
- **后端切换红线**：仅在 CoreDevice 建连失败或新 screen 确认无输入能力且零派发、清理完成时允许切换；任何启动/触摸/输入/结果不明之后绝不跨后端重试。

## 5. 屏幕、输入与剪贴板恢复

- **后台离主线程分析（`IOSPhoneScreen.observe`）**：PNG 解码、RGBA、Vision OCR（≤ 200 元素 / 24 KiB）、像素匹配与标号 JPEG 绘制（长边 ≤ 1280，≤ 880 KiB）全在后台串行队列 + `autoreleasepool` 完成，仅返回自有 `Data`/几何信息。
- **画面复核容差**：动作前重新捕获并绑定 `session`/`generation`/`screen token`/方向/120s 含睡眠有效期；允许窄幅有限容差，整图变色、文本/几何变化与键盘过渡均拒绝。
- **触摸与文本**：CoreDevice 触摸仅支持 portrait 方向（横屏拒）；文本上限 4096 UTF-8 字节（ASCII 1024），启发式拒绝 3–8 位纯数字 OTP/PIN；CoreDevice 非 ASCII 经 RAM 保存原剪贴板（≤ 16 项 / 4 MiB），临时 `localOnly` + 10 分钟过期 + 12 秒单次派发资格，派发 Command+V 后不做读屏也不自动派发回车，返回固定核对回执，用户回前台后按独立入口恢复剪贴板。
- **结果上限**：runner `/result` 校验文本 ≤ 512 KiB、图片 base64 ≤ 1200 KiB、整包 JSON ≤ 2 MiB，超限拒绝不截断。
- **宠物 PiP 协同**：见 [../pet-overlay-tests/README.md](../pet-overlay-tests/README.md)；PiP 仅在任务期或用户开启 `alwaysShow` 时激活，不代替用户逐次确认。
