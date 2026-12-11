# 鸿蒙语音、朗读、通话与实时字幕契约

汇总鸿蒙端语音输入（`dsh/voice`）、朗读与通话播放/采集（`dsh/speech`）及系统离线实时字幕（`dsh/streaming_asr`）的协议契约与资源隔离规则。原生朗读 PCM 底层实现细节另见 [speech-pcm.md](speech-pcm.md)。

## 1. 源码职责分布（`app/ohos/entry/src/main/ets/plugins/`）

| 模块 | 职责 |
|---|---|
| `VoicePlugin.ets` / `OhosVoiceRecorder.ets` | `dsh/voice` 听写、录音及 `streamingPcm`（`pcm`/`pcmReset`）分流入口 |
| `SpeechPlugin.ets` / `OhosSpeechCall.ets` | `dsh/speech` 双向方法通道、13 项朗读/通话方法调度、打断 duck 与前景常亮 |
| `OhosCallCapture.ets` / `CallEnergyGate.ets` / `VoicePcmTap.ets` | 通话单 `AudioCapturer`（640B 帧、300ms 前卷、110s WAV 上限）、与 Android 同常数的 `quick`/`normal`/`patient` 能量判停、单订阅 PCM 分流 |
| `StreamingAsrPlugin.ets` | `dsh/streaming_asr` 系统离线实时字幕（消费 `VoicePcmTap`） |

## 2. 语音输入与录音（`dsh/voice` + `dsh/voice/events`）

消费者：`app/lib/ui/chat/voice/voice_bridge.dart`、`voice_controller.dart`。

- **方法**：
  - `capabilities`：返回 `{recognizer, recorder, systemUnreliable, environmentId}`（识别工厂创建成功才报 `recognizer`，录音按 `SystemCapability.Multimedia.Audio.Core` 判断）。
  - `permission` / `requestPermission` / `openSettings`：查或申请 `MICROPHONE`（仅拒绝且 `dialogShownResults[0] === false` 才返回 `blocked`）；`openSettings` 走 `requestPermissionOnSetting`。
  - `startRecognizer(sessionId)`：缺省 `zh-CN`，显式其他语言返回 `details.code = 12`。
  - `startRecorder(sessionId, maxSeconds)`：时长限制 `1–600s`（16 kHz / 单声道 / PCM16LE WAV）。
  - `stop` / `cancel`：`stop` 结束识别（终文走事件）或等待真实释放后返回 WAV `Uint8Array`（空录音为 `null`）；`cancel` 先阻断旧事件再等物理释放（释放失败保留占用以便后续重试）。
- **事件流（`dsh/voice/events`）**：每条必带数字 `sessionId`，类型包括 `level`、`partial`、`final`、`error`、`limit`、`end`。
- **共享资源约束**：普通听写、通话采集与插件媒体录音共享进程内单物理麦克风租约 `VoiceMicLease`；系统听写（`HmsVoiceRecognizer`）与实时字幕（`HmsStreamingAsr`）共享单 ASR 引擎准入令牌（空闲预热的听写可被让出，活动中互返 `busy`）。

## 3. 朗读与语音通话（`dsh/speech`）

`dsh/speech` 为双向 MethodChannel（原生通过 `invokeMethod('event', map)` 回调，无独立 EventChannel）。

### 3.1 PCM 播放与通话电平

- `open(id, rate, call, levels)`：固定 `24 kHz / mono / PCM16LE`（其他采样率在创建 renderer 前返回 `false`）。`call=true` 使用 `STREAM_USAGE_VOICE_COMMUNICATION`，在 `start` 前 `setDefaultOutputDevice`（默认 `SPEAKER`，内部 `setSpeaker` 可切 `EARPIECE`，耳机接入时硬件路由优先）。
- `write` / `waiting` / `end` / `stop` / `duck`：保持有界背压队列与 `0.25`/`1.0` 音量 duck；`stop` 立即取消电平任务并等待物理释放。
- `playLevel` 事件：当 `levels=true` 时，通过 API 19 `getAudioTimestampInfoSync().framePos` 确认每个 40ms（960 样本）窗口真正播出后上报 `{id, value}`（有符号 RMS 经 `(-50, -10) dBFS` 归一到 `0..1`）；不得用 `writeData` 提交字节或墙钟估算已听进度。若已提交 PCM 后收到 `outputDeviceChangeWithInfo` 或 `framePos` 回退，直接以 `error` 终止本次播放避免误累计。`writeData` 回调内仅做内存拷贝与累加，不调用 timestamp/MethodChannel/AudioRenderer API。

### 3.2 通话采集与打断

- `callStart(bargeIn, pause)`：仅当麦克风权限、`VoiceMicLease` 与前台窗口常亮均就绪时返回 `ok`；否则明确返回 `permission`、`microphone` 或 `unavailable`。
- 采集器采用单 `AudioCapturer` 输出 640 字节帧，内置 300ms 前卷与 110s WAV 上限，经 `CallEnergyGate` 按 `quick`/`normal`/`patient` 三档判停，并经 `VoicePcmTap` 供实时字幕单订阅消费（不另占麦克风）。

## 4. 系统离线实时字幕（`dsh/streaming_asr`）

为鸿蒙新增通道（Android 走 Dart isolate / sherpa FFI），采用 Core Speech Kit 离线普通话识别，消费通话采集器的 PCM tap，无需额外模型下载或 NDK 依赖。

| 入口 / 事件 | 负载 | 约束 |
|---|---|---|
| `start` | `{run}`（递增正安全整数） | 需前台 Ability；旧引擎确认 `shutdown` 后才分配新引擎 |
| `feed` | `{run, bytes: Uint8Array(640)}` | 16 kHz / mono / PCM16LE；立即拷贝，最多排队 50 帧，过载明确报 `error` 不静默丢帧 |
| `stop` | `{run, finalize}` | `finalize=false` 立即失效旧结果并清空待写队列；`true` 写完已收队列等回调后 `shutdown` |
| `event` | `{run, type: 'partial'\|'final', text}` 或 `{run, type: 'error', reason}` | `text` 为当前句而非整场累积；失败走错误流不伪装识别文本 |

物理句柄独立于 Flutter 逻辑会话；若 `shutdown` 失败，保留共享 ASR 令牌不分配第二个引擎，由显式 `stop` 或下次 `start` 重试清理。
