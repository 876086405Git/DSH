# iOS 原生通道核对

Flutter 的 `MethodChannel` 即使 iOS 未注册同名通道也能编译通过。当前 `app/lib` 直接声明的 59 条 `dsh/*` 通道中，iOS 注册或显式提供空事件流的有 36 条，其余 23 条按来源归类如下。`tooling/ios/test-channel-contract.py` 自动校验语音方法与 iOS 分发器一致，并要求任何新增共享通道在 iOS 注册或于下表及脚本例外集中明确登记。

下表按源码调用路径记录没有同名 iOS 通道的情况：

| 通道 | 当前 iOS 路径 | 后续工作 |
| --- | --- | --- |
| `dsh/companion_maps` | 本期地图交接只接了 Android；iOS 缺少通道时如实显示不可用，已有记录仍可查看和复制地址，不声称已经打开地图 | iOS 地图交接需单独实现 |
| `dsh/companion_reminders` | 伙伴小屋本机提醒只接了 Android 精确闹钟；iOS 上调用失败时提醒如实显示「还没设上」 | iOS 本机提醒需用 UNUserNotificationCenter 单独实现 |
| `dsh/companion_embeddings` | 伙伴小屋的本地语义检索只接了 Android（ONNX 小模型按需下载）；iOS 上调用失败时退回关键词检索 | iOS 本地向量需用 Core ML 单独实现 |
| `dsh/companion/always_on` | 伙伴常驻（前台服务保活）只接了 Android；iOS 上调用报缺少通道时按未开启处理 | iOS 没有对应的常驻机制，暂不移植 |
| `dsh/companion` | 伙伴「她会留意你的通知」只接了 Android（NotificationListenerService）；iOS 上入口不显示，调用缺少通道时按未开启处理 | iOS 不允许读取别的 App 的通知，不移植 |
| `dsh/companion_screen/state` | 伙伴看屏的屏幕状态事件只接了 Android（沿用手机操控）；iOS 上常驻不会开启，观察器从不订阅这条事件流 | iOS 不提供同类能力，暂不移植 |
| `dsh/attachment-files` | OHOS 专用附件接口 | 无需移植；iOS 走自己的文件入口 |
| `dsh/authorized-workspaces` | OHOS 手机文件夹授权（系统目录选择与持久授权）；Dart 侧尚未接入界面 | 无需移植；iOS 的工作目录授权走自己的路径 |
| `dsh/dynamic_color` | 缺失时退回预设配色 | 壁纸取色未实现 |
| `dsh/media_video` | 缺原生解码/纹理；页面明确说明不可在 App 内播放，并保留相册保存与外部打开 | **仍需实现 iOS 视频预览** |
| `dsh/paste` | 仅 OHOS（`PasteReader.ohos`）：系统粘贴按钮；其他平台用 Flutter 剪贴板 | 无需移植 |
| `dsh/phone/preview` | Android 后台预览流 | iOS 后台预览能力未对齐 |
| `dsh/phone/trace` | 手机操控按步计时的导出，只在 Android 开发者选项里 | iOS 没有同一套原生手机操控，暂不移植 |
| `dsh/phone/operator` | 手机快档仅接 Android；`app.dart` 只在 `Platform.isAndroid` 时挂载桥，iOS 目录不发布 `task` | 本轮不移植，无需注册占位通道 |
| `dsh/phone/settings_observing` | Android 手机设置页状态轮询租约（`operatingSystemProvider == 'android'` 门控）；离开设置页时暂停 2s 轮询 | iOS 没有同一套原生手机操控，无需移植 |
| `dsh/picture_shortcut` | 缺失时返回“不支持” | iOS 快捷方式用另一入口 |
| `dsh/root` | 仅 Android：插件门控 Root（门控状态、审批策略、UID 0 PTY）；`localRootSyncProvider` 只在 `Platform.isAndroid` 时挂载，其余入口均判 `operatingSystemProvider == 'android'` | iOS 无 Root 模型，不移植 |
| `dsh/root/events` | 仅 Android：`dsh/root` 的门控快照与 PTY 输出事件；iOS 从不订阅 | 同上，不移植 |
| `dsh/secrets` | iOS 使用 Keychain 的 FlutterSecureStorage | 无需移植 OHOS 密钥接口 |
| `dsh/streaming_asr` | 仅 OHOS（`operatingSystemProvider == 'ohos'`）：系统流式识别做实时字幕；iOS 走 `dsh/voice` 与模型 | 无需移植 |
| `dsh/update` | Android 应用内安装器 | iOS 更新入口需单独设计，不能复用 APK 安装 |
| `dsh/web-files` | 仅 Android WebView 显式连接此选择器 | 核对 iOS WebKit 文件上传实际行为 |
| `dsh/windows` | 仅 Windows 桌面端（系统托盘、窗口控制与防火墙提权）；`Platform.isWindows` 门控 | 无需移植 |

同名通道的**方法**也需核对：`dsh/media` 的 `saveVideoFile` 已补成 iOS 相册写入（编译和静态契约已验证，实际相册写入尚未做）；`dsh/voice` 的 `streamingPcm` 仍缺少 iOS 原生实时 PCM 帧（调用方捕获失败后回退到原来的识别方式）；`dsh/pet_overlay` 的 `configureCompanion` 和 `reloadPack` 在 iOS 宠物画中画中尚无对应处理，因此 iOS 设置不再提供网页伙伴悬浮渲染选择，控制器也不会启动该路线。App 内伙伴页面不受此限制。`dsh/notify/actions` 在 iOS 注册为空事件流，不属于缺失通道。`dsh/phone` 的 `androidShellStatus` / `configureAndroidShell` 新增 Android 专属的 `root` 后端与状态字段、`dsh/update` 的安装路线新增 `root`；两者在 iOS 都走不到（Android Shell 页与 APK 安装器只在 Android 展示，Root 选项还需本机 Root 插件解锁），Swift 不改。

这个清单只证明通道注册与静态调用关系，不证明真实设备上的麦克风、播放、后台或 WebKit 行为。新增共享 UI 功能若调用原生通道，应核对 iOS 注册、每个方法的返回类型和真机路径。

## 内核特化与 guest 的验证范围

共享内核升级时，`specialize-runtime.py` 对图片、HOME、诊断文案、活动时钟和 guest 输入的每处精确替换都须重新匹配。`guest-runtime-fixture.py` 从组合配置读取版本，并要求独立前缀的 `target-report.json` 来自实际补丁流程。`guest-tests/runtime.test.mjs` 使用当前内核的工具注册表、SessionData 和 SessionStore，执行原有审批、单次票据、暂停恢复、Node Worker 与文件系统行为断言；Linux 通道由记录边界替代，因此通过并不证明 iSH 已执行命令。

`guest-tests/attachment-home.test.mjs` 使用真实特化后的附件存储和真实磁盘 I/O，覆盖新建与已有默认 HOME、同步失败重试，以及自定义、失配和非规范 HOME 的既有边界。它不执行 ImageIO 或原生发布 owner。图片编解码、iSH、容器授权和进程恢复仍需 `ios-guest.yml` 中的 Apple 构建与模拟器路径，并在真机核实。
