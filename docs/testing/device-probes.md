# Android 模拟器与真机调试探针

汇总可复用的 debug 验收入口（仅限测试模拟器/开发机，正式 Release 包不启用）。

## 1. 桌宠浮窗动作探针（`app/lib/dev/pet_actions_probe_main.dart`）

独立 debug 入口（`main.dart` 不引用，非 debug 模式直接拒绝），用进程内 `127.0.0.1` HTTP/WS 夹具代替 Host 与语音识别模型，覆盖「问一句 / 允许本次 / 拒绝 / 简单问题 / 语音回填」完整原生浮窗链路。

### 真实链路与受控替换

| 场景 | 真实执行链路 | 受控替换 |
|---|---|---|
| 问一句（原/新会话） | `PET_PROBE ask` → 原生输入条 → `dsh/pet_overlay` → `PetOverlayActions` → `ChatController` → `DshClient` HTTP RPC / mux | `FakeDsh` 进程内回环 Host，无外部网络或账号 |
| 审批 / 简单问题 | 控制端写 waterfall 到真实 WS → `ChatAlertsController` 生成 token → 原生浮窗气泡 → 点击 → `$events/result` | `FakeAlertSource` 提供固定工具文本与会话列表 |
| 语音回填 | 原生按住说话 / 前台回退 `PetVoiceDialog` → 真实 `speech/transcribe` HTTP 请求 → 回填输入框且不自动发送 | 本地模型固定返回 `probe voice words`（前台回退用 1s 合成 PCM16 WAV） |

### 运行命令

```bash
# 1. 本地 Dart smoke（不经过 Android MethodChannel）
(cd app && TZ=Asia/Shanghai flutter test --no-pub tool/pet_actions_probe_smoke_test.dart)
python3 -m py_compile app/tool/pet_actions_probe.py

# 2. 只读硬件输入预检（确认 event2 轴范围、正 deviceId、旋转 0）
python3 app/tool/pet_actions_probe.py --serial emulator-5556 --check-hardware

# 3. 构建并安装到 Android 35 x86_64 模拟器（720x1280 竖屏）
tooling/build-apk.sh --debug -f x64 -t lib/dev/pet_actions_probe_main.dart
adb -s emulator-5556 install -r app/build/app/outputs/flutter-apk/app-x64-debug.apk
adb -s emulator-5556 shell appops set io.github.ccch1mneyyy.dsh_app SYSTEM_ALERT_WINDOW allow
adb -s emulator-5556 shell pm grant io.github.ccch1mneyyy.dsh_app android.permission.RECORD_AUDIO
adb -s emulator-5556 shell am force-stop io.github.ccch1mneyyy.dsh_app
adb -s emulator-5556 shell monkey -p io.github.ccch1mneyyy.dsh_app -c android.intent.category.LAUNCHER 1
python3 app/tool/pet_actions_probe.py --serial emulator-5556 --output /tmp/pet-actions-probe-result.json
```

- **防误触与硬件点击**：原生审批/问题按钮保留 600ms 防误触和 `PromptInputPolicy`（拒绝 `deviceId <= 0` 的 `adb input tap` 与无障碍注入），脚本经 `sendevent /dev/input/event2` 模拟硬件触点；不得放宽正式 guard。
- **手动诊断接口**（设备回环 `38080`，脚本转发本机 `38081`）：`GET /state`、`POST /approval`、`POST /question`。每次重跑前先 `am force-stop`，验收完毕装回普通构建即可退出。

---

## 2. 桌面图标切换探针（`LauncherIconPlugin`）

### 行为不变量

- 首次从默认雾蓝（`LauncherMist`）切换到其他图标时，原默认入口暂留到用户回到桌面后再禁用，避免 Android 直接杀死由该组件打开的前台任务（含 App 内打开的文件选择器/浏览器登录页）。
- 非默认入口之间切换使用 `DEFAULT` 恢复 manifest 禁用态，不重建 Activity；回到雾蓝时启用 `LauncherMistAlt`。
- `LauncherIconPlugin` 在 Stop / Destroy、`set` 完成、进程启动及新任务 Resume 时重检清理条件；锁屏、熄屏、任务顶部为外部 Activity 或无法确认顶部时继续等待。

### Debug 广播探针（仅 `FLAG_DEBUGGABLE` + `android.permission.DUMP`）

```bash
export ANDROID_SERIAL=emulator-5556
pkg=io.github.ccch1mneyyy.dsh_app
probe() { adb shell am broadcast -a "$pkg.ICON_PROBE" -p "$pkg" "$@"; }

# 常规切换与回到桌面清理
probe --es cmd state --es seq before
probe --es cmd set --es id night --es seq night
adb shell input keyevent KEYCODE_HOME
probe --es cmd state --es seq home
adb logcat -d -s DshIconProbe:I '*:S'
adb shell cmd package query-activities --brief --components -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p "$pkg"
```

- **重置为初始默认入口**（不清除 App 数据）：

```bash
probe --es cmd set --es id mist
adb root && adb wait-for-device && adb shell am force-stop "$pkg"
for alias in LauncherMist LauncherMistAlt LauncherNight LauncherFrost LauncherInk; do
  adb shell pm default-state --user 0 "$pkg/.$alias"
done
adb shell am start -n "$pkg/.LauncherMist"
```

- **必测路径**：默认→非默认→Home；连续快速切换→Home；切后回雾蓝取消延迟；非默认间切换→`MistAlt`；划掉 Recents（可用 `cmd finish` 测 Destroy 兜底）；开外部选择器（`cmd picker`）后切换→返回再 Home；切后强停重启恢复；熄屏/锁屏后解锁再 Home；以及用 `cmd hold`（≤8s）→ `cmd set` → `KEYCODE_HOME` → `cmd release` 复现 Home 与串行 worker 竞态。
- **验证边界**：纯 JVM `LauncherIconsTest` 只覆盖策略逻辑，不能代替 Android 生命周期、组件状态与各 OEM 桌面缓存刷新实测。
