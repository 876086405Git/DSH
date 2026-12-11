# 鸿蒙平台通道（ArkTS MethodChannel）契约

汇总 `app/ohos/entry/src/main/ets/` 与 Dart 之间的平台通道协议、所有权边界及与 Android 的明确差异。异步资源通用铁律：**逻辑取消（owner/Ability/Engine 退休）与物理资源释放（picker、分享面板、播放器、FD）分离**——迟到结果不得交付新 owner，未确认关闭/释放前不得伪报空闲或并发抢占。

## 1. 通道总览与核心行为

| 通道 | 核心方法 / 事件 | 鸿蒙实现与边界 |
|---|---|---|
| `dev.fluttercommunity.plus/connectivity` (+ `_status`) | `check` / EventChannel | 返回去重排序后的 `List<String>`（`wifi`/`mobile`/`ethernet`/`bluetooth`/`vpn`/`other`/`none`）；仅 `netId === 0` 为 `none`，查询失败报 `ohos_network_query`，订阅失败报 `ohos_network_watch`（不伪造 `none`）；按 generation 与顺序号防止旧回调覆盖。 |
| `dsh/app` | `getTimeZoneId`, `bringToFront`, `setRefreshRateMode`, `setFrameActive`, `scanQrCode` | 时区取 `i18n.getTimeZone().getID()`；`bringToFront` 仅拉起自身 UIAbility；刷新率支持 `auto`/`max`/`system`（经 `LTPODispatchHighFrameRate`，`auto` 下 `setFrameActive` 约每秒续期）；扫码走 Scan Kit 默认单码页（取消返回 `null`）。 |
| `dsh/links` | `ready` / 原生回调 `link` | `ready` 返回 `true` 并按序回放等待链接（重复调用不重放）；原生推送 `{uri}` Map，外来不可读文件推 `{error: 'unreadable', name: null}`；冷/热外来文件 URI 在授权失效前即时复制到受控缓存。 |
| `dsh/files`, `dsh/media` | `resolveGuest`, `listOutputs`, `open`, `saveToDownloads`, `pdfInfo`, `pdfPage`, `pdfClose`, 相册保存 | `resolveGuest` 经宿主 `openUserFile` 复制工作区/缓存普通文件；`listOutputs` 遍历 `<guestRoot>/root/workspace/DSH-Go`（深度 ≤3、最多 500 项，跳过隐藏与 symlink）；`open` 不支持 `chooser=true`；`saveToDownloads` 走 `DocumentViewPicker.save` 返回用户所选 URI。PDF 预览经 `HmsPdfPages` 接入 PDFKit（宽 64–2400，高 1–4800，返回 PNG `Uint8Array`），不可用时返回 `ohos_unsupported` 回退系统打开。 |
| 附件文件选择（`dsh/files`） | 选文件 + `release` | 经 `fs.open(uri)` 每次 ≤256 KiB 复制到 `cacheDir` 下 `mkdtemp` 独立目录（展示名不进路径），有序返回 `name/path/size/problem`，Dart 在 `finally` 按 `owner` 调 `release` 清理。 |
| `dsh/native-files` | `capabilities`, `pick`, `read`, `cancel` | 前台 + `userGesture:true` + 32 位 `owner`；普通请求 1–4 文件（单 ≤8 MiB / 总 ≤16 MiB），`own:true` 单文件上限更大；`read` 仅认当前 `owner` 与随机 handle（每次 1–64 KiB，EOF 返回 `null`），不接受任意本地路径，不持久化 grant。 |
| `dsh/web-files` | `pick`, `cancel` | 对接 `web_file_chooser.dart`；`DocumentViewPicker` 单选 1 / 多选 ≤500，将 HTML `acceptTypes` 映射为后缀筛选。模块级单物理 picker 槽，cancel/detach 立即结束回调并使迟到结果失效，但不宣称关闭系统面板。 |
| `dsh/notify` (+ `/taps`, `/actions`) | `status`, `show`, `cancel*`, `requestPermission`, `openSettings` | 使用 `SERVICE_INFORMATION` 槽位与锁屏安全文本；同 group/key 用稳定 SHA256 标签更新，与 `cancel` 串行；`cancelAll` 仅清本插件 `dsh-chat:` 通知；`taps` 经安装期 HMAC 校验后导航；`actions`/`actionResult` 返回 `ohos_unsupported`（通知内仅「打开应用处理」，不做通知外直接审批）。 |
| `dev.fluttercommunity.plus/share`, `dsh/share` | 分享发出 + 冷/热接收 | 经 HMS ShareKit 发出（`HmsSharePlugin`/`HmsShareInbox`）并注册 `ohos.want.action.sendData`；接收 URI 即时复制至受控缓存。仅可靠 `completed` 映射成功，先收到 `dismiss` 返回不可判状态，物理面板未结算不换 owner。 |
| `dsh/performance` (+ `/events`) | `snapshot` / EventChannel | 内存取 `hidebug.getSystemMemInfo().totalMem`；`tier` 按 Android 同门槛（<5 GiB 或 ≤2 核 `low`；≥5 GiB 且 ≥4 核且 ≥90Hz `high`；其余 `medium`）；`supportedRefreshRates` 取 `display` API；`lowRam`/`mediaPerformanceClass` 填 `null`；`apiVersion` 独立键不填 Android `sdkInt`；热状态上报 OH 八级（`COOL`..`ESCAPE`，`platform: 'ohos'`）。 |
| `dsh/diagnostics` | 设备事实、持久日志、`collectSystemIme`/`cancelSystemIme` | 与 `performance` 共享 `OhosDeviceFacts.ets`；`RuntimeController` 将脱敏后的 `RuntimeLogs` 批量写入 `PersistedRuntimeLog`（`engine.log`/`.1`，有界队列与轮转）。键盘几何诊断复用 `collectSystemIme`，`source: 'ohosWindowGeometry'`，上报 `willShow`/`willHide`/`didShow`/`didHide`/`height`/`avoidArea`（单位 px，`TYPE_KEYBOARD`），不伪装 Android `ime`。 |
| `dsh/media_video` | `open`, `poster`, `play`, `pause`, `seek`, `state`, `close` | 聊天视频原生后端；`open` 返回 `{texture, width, height, durationMs}`（≤20s，先退休旧播放器）；`poster` 返回最长边 512 / 质量 80 的 JPEG（≤10s）；仅前台可 `play`；未知纹理先报 `closed` 再判 `notImplemented`。 |
| `dsh/native-media` (+ `/events`) | `capabilities`, `activate`, `play`, `pause`, `resume`, `stop` | 插件媒体通道，按 SysCap 广告 `audio` / `voice`（不广告 `overlay`）；用安全 FD 喂 `AVPlayer`，不传路径或 URL；录音与 `dsh/voice` 共用单物理麦克风租约 `VoiceMicLease`（普通听写优先，等待插件释放后才开麦）。 |
| `dsh/picture_shortcut` | `pin` | AppGallery Kit 图片桌面快捷方式；校验 `png`（≤2 MiB）与 `label`（空白回退 `DSH Go`，≤24 码点）；不支持返回 `{supported: false, requested: false}`，失败/取消返回 `{supported: true, requested: false}`。 |
| `dsh/companion_widget` | `update` | 伙伴桌面卡片后端（`CompanionFormAbility` + `widget/pages/CompanionCard.ets`）；接收 `{name, activity, status, untilMs, statusAsleep, statusWaiting, bond}`，无额外平台门。 |
| `dsh/islands` | `attach`, `setDark`, `setTextZoom`, `pause`, `resume`, `destroy`, `device`, `appPss` | 与 Android 同协议，经 `fork-fixes` 支持深色与 `rendererGone`/`trimMemory` 回调；`device` 不含 Android `webView` 字段。 |

## 2. 平台隐藏与真机校验原则

- 仅属于鸿蒙的分支在 Dart 侧判断 `operatingSystemProvider == 'ohos'`，不得用 `androidSystemFeaturesProvider == false` 代指鸿蒙。
- HMS 能力（ShareKit、PDFKit、Scan Kit、Core Speech Kit、AppGallery Kit）用 `tooling/ohos/check-arkts.sh --hms-stubs` 可过严格 ArkTS 编译，但**仅检查调用方签名，不代表真机通过**；真机发布与验收见 [distribution-builds.md](distribution-builds.md) 与 [device-validation.md](device-validation.md)。
