# 桥 HTTP 契约：错误与能力协商

桥继续使用 `/dsh-go/v1`。认证通过后，`GET /dsh-go/v1/capabilities` 返回协议主版本、桥实现版本和已实现的路由家族；`HEAD` 返回相同响应元数据而不带正文。客户端按 `v` 比较可解析的协议；`bridge` 只供诊断，不能按它推断权限或资源是否存在。

## 响应

```json
{
  "v": 1,
  "bridge": "0.5.0",
  "capabilities": [
    "inventory", "occupancy", "native-ui", "native-stream",
    "native-media", "native-files", "native-mentions", "native-fences",
    "native-hooks", "native-storage", "native-canvas", "native-attachments",
    "plugin-config", "session-deletion",
    "companion", "companion-prompt-context", "companion-recall", "companion-signals",
    "speech", "exec-hosts", "agent-backends"
  ]
}
```

`bridge` 由桥的 package.json 提供，示例值不是兼容门槛。既有协议族是当前实现的固定声明；`host-terminal` 仅在桥的执行依赖与有效终端配置就绪时追加。新增名字可以被旧客户端忽略，已有名字不改变含义。缺少协议响应与 `capabilities: []` 不同：前者是旧桥或无法协商，后者明确没有宣告能力。

| 能力 | 已实现的路由家族 |
|---|---|
| `inventory` | GET/HEAD `/inventory` |
| `occupancy` | POST `/occupancy` |
| `native-ui` | `/contributions`、`/views/...`、`/invoke`、`/assets/...` |
| `native-stream` | WS `/stream`；仍需当前连接 hello/welcome 协商 |
| `native-media` | `/media/...`；仍需有效媒体 lease |
| `native-files` | `/files/{request}/upload`、`/complete`；仍需当前文件选择请求 |
| `native-mentions` | POST `/mentions/query`（聚合只读 `@` 提及源） |
| `native-fences` | POST `/fence/render`（自定义代码围栏声明式视图） |
| `native-hooks` | POST `/hooks/before-send`、POST `/hooks/event` 及流 `lifecycle.event` 帧 |
| `native-storage` | DELETE `/storage/{pkg}` 及插件私有 KV 存储运行时 |
| `native-canvas` | GET/HEAD `/canvas/{pkg}/{id}/_manifest` 及 `/canvas/{pkg}/{id}/{path}` |
| `native-attachments` | GET `/attachments/{pkg}/{token}?stream={conn}`（单次消费暂存附件，`{conn}` 为持有该附件的流连接 ID） |
| `plugin-config` | `/plugin-config`、`/plugin-config/{entryId}` |
| `session-deletion` | `/sessions/deletion`、`/sessions/delete` |
| `companion` | companion 状态、events、memories、context、export、screen-lines |
| `companion-prompt-context` | `/companion/prompt-context` |
| `companion-recall` | `/companion/recall` 及 bind/revoke/bindings |
| `companion-signals` | `/companion/signals`、`/companion/signals/stream` |
| `speech` | `/speech`、`/speech/tts`、`/speech/asr` |
| `exec-hosts` | GET/HEAD `/exec-hosts`；WS `/exec-hosts/channel` 还要求本机 App 通道已启用 |
| `agent-backends` | GET/HEAD `/agent-backends`、`/agent-backends/sessions`、`/agent-backends/image`；WS `/agent-backends/channel`；正式 Remote `agentBackends/call`、`agentBackends/watch`、`agentBackends/image` |
| `host-terminal` | 桥的 `hostTerminal/*` Gateway 端点；仅当前 Host 池可用时声明，见[主机终端](#主机终端) |

能力只说明协议代码存在。删除前必须重新读取 `/sessions/deletion` 并取得 `supported: true`；回忆、signals、媒体与文件继续检查其既有运行状态、用户同意、归属和当前代次。固定列表既不授权删除，也不表示已经启用任何插件。GET 与 HEAD 都走已有 Connection 认证和 Host/Origin 守卫，响应 `Cache-Control: no-store`；其他方法是 405 `method-not-allowed`。

## 主机终端

桥的 `hostTerminal/*` 创建由 Host 持有的终端，不创建 DSH 会话或激活 Agent。会话终端仍走引擎的 `terminal/*`，两者配额互不相干。Host 池的上限是当前 terminalController 有效配置里的 `maxTerminals`（只读），空闲回收沿用同一套 TerminalRetention 规则。

终端的屏幕、回收和 shell 解析（BrowserTerminal、TerminalRetention、resolveShell、discoverShells）在运行时从本机引擎加载：`profileContext.installAnchor` 经 `createRequire` 解析 `@deepseek-ai/dsh-api-terminal-controller/src/*`，桥里不带引擎代码（`lib/terminals/engine.js`）。这个包只以 TypeScript 发布这几个导出，Node 不对 node_modules 里的文件去类型，所以导入期间挂一个只认该包 `src/` 目录的 load 钩子，用 `stripTypeScriptTypes` 转译，导完即撤。加载失败或导出不全时不发布 Host 池，能力就是关闭的；这个判断只在 `terminals/mount.js` 一处。引擎的 subprocess 公开声明 `pty:false`（OHOS）时同样不报能力。独立 agent-host 不挂这套服务。

### 能力发现

- 直连 HTTP：`GET /dsh-go/v1/capabilities` 的 `capabilities` 数组里有字符串 `host-terminal` 才可用；它随运行状态增减，不是固定声明。
- Relay：调 unary `hostTerminal/capabilities`，得到 `{"hostTerminal":true}` 或 `{"hostTerminal":false}`。旧 Host 没放行这个端点时会得到 `METHOD_NOT_ALLOWED` / `gateway/invocation-unavailable`，按不支持处理。
- Relay 需要放行的十个端点：`hostTerminal/capabilities`、`environment`、`list`、`create`、`write`、`resize`、`rename`、`close` 是 unary；`hostTerminal/retain`、`hostTerminal/follow` 是 stream。

能力为真不保证某个目录、shell 或 PTY 一定能分配，create 时的 I/O 错误照常返回。

### 端点

所有端点都要求当前 invocation 的 peer 是未撤销的 owner，否则 `owner-required`；请求里的身份字段不算数。参数形状与对应的 `terminal/*` 相同、去掉会话参数；只有 create 包在 `request` 里。池不可用时，除 capabilities 外都返回 `terminal/unavailable`。

| 端点 | 请求 args | 成功结果 |
|---|---|---|
| `hostTerminal/capabilities` | `{}` | `{"hostTerminal":true}` |
| `hostTerminal/environment` | `{}` | `{"cwd":"/home/user","maxInputBytes":65536,"maxBufferedBytes":2097152,"maxCols":500,"maxRows":200,"scrollback":1000}` |
| `hostTerminal/list` | `{}` | info 数组，空池为 `[]` |
| `hostTerminal/create` | `{"request":{"id":"host-1","cols":80,"rows":24,"cwd":"/home/user/My Project","initialInput":"claude --resume"}}` | info |
| `hostTerminal/retain`（流） | `{"id":"host-1"}` | 首帧 `{"type":"retained"}`，之后保持到取消或终端关闭 |
| `hostTerminal/follow`（流） | `{"id":"host-1","attachmentId":"window-1"}` | snapshot，然后 output / state 帧 |
| `hostTerminal/write` | `{"id":"host-1","attachmentId":"window-1","data":"ls\r"}` | 无值；终端确认收下后才返回 |
| `hostTerminal/resize` | `{"id":"host-1","attachmentId":"window-1","cols":100,"rows":30}` | 无值；尺寸改好后才返回 |
| `hostTerminal/rename` | `{"id":"host-1","title":"构建"}` | 无值 |
| `hostTerminal/close` | `{"id":"host-1"}` | 无值；进程结束、清理完才返回 |

info：

```json
{
  "id": "host-1",
  "shell": {"path": "/bin/bash", "name": "bash", "args": []},
  "title": "bash",
  "cwd": "/home/user/My Project",
  "cols": 80, "rows": 24,
  "state": "running", "exitCode": null,
  "origin": "user", "control": "user"
}
```

`state` 是 `running`、`exited` 或 `failed`；分配到 PTY 后初始化失败的记录以 `failed` 和 `error` 字段留在 list 里，直到清理完成。

create 的参数：

- `id` 必填，`^[\w-]{1,128}$`，由客户端生成。同一个 id 的终端还在时再次 create 返回同一个终端的 info，不新开 shell，也不再投送 initialInput。已经 close 的 id 在桥的这次生命周期里不能再用（`terminal/unavailable`）。
- `cols` 2～`maxCols`、`rows` 1～`maxRows`，整数。
- `cwd` 可省略，省略时用 workingDirectory 的默认目录；相对路径以默认目录为基准。不存在或不是目录返回 `bad-request`，不分配 PTY，同一 id 之后可以再试。
- `initialInput` 可省略，只能是一行：含 `\r` 或 `\n` 返回 `bad-request`，UTF-8 超过 `maxInputBytes` 也是 `bad-request`。
- `shellPath` 可省略，须是主机 shell 列表里的一项，否则 `bad-request`。不接受自定义环境变量。

initialInput 的投送：create 在 PTY 分配好后就返回，不等预填。终端出现第一段非空输出（通常是提示符）并画到屏幕上之后，桥把 initialInput 原样写入一次，不补回车，所以它停在命令行上等用户按回车。终端一直没有输出就一直不投送，没有超时补投。一旦开始写，无论成败都不会再写第二次：重连、新的 follow、同 id 的 create 都不会重发；写失败只记日志。用户在预填之前打的字照常写入；预填开始之后的输入排在它后面。

### follow 的帧

每次 follow 先收到一帧完整 snapshot：

```json
{
  "type": "snapshot",
  "sequence": 0,
  "screen": "",
  "writable": true,
  "info": {"id": "host-1", "...": "...", "controllerId": "window-1"}
}
```

之后是：

- `{"type":"output","sequence":1,"data":"$ "}`：`sequence` 在这条流里递增，`data` 是原始终端字节（含转义序列）。
- `{"type":"state","writable":false,"info":{...}}`：控制权或进程状态变化时发出，没有 `sequence`。

`attachmentId` 由客户端生成，`^[\w:-]{1,256}$`，代表一个窗口；同一个 attachmentId 已有活动的 follow 时再开返回 `bad-request`。最新的 follow 拿到输入控制：它的 snapshot/state 里 `writable` 为 true，`info.controllerId` 等于它自己的 attachmentId；旧的 follow 收到 `writable:false` 的 state 帧（不带 controllerId），继续收输出。write/resize 必须带当前有控制权的 attachmentId。进程结束时会收到 `info.state` 为 `exited`、带 `exitCode` 的 state 帧；close 后流正常结束。

write/resize 按 attachment 依次交给终端，终端确认后 unary 才返回；确认不作为帧转发。错误：

- `terminal/control-unavailable`，`details.reason` 为 `read-only`（不是当前控制者）或 `not-running`（进程已结束）。
- `bad-request`：`data` 超过 `maxInputBytes`、尺寸越界，或这个 attachment 未确认的输入超过 `maxBufferedBytes`（此时该 follow 也会被结束）。
- `terminal/unavailable`：attachment 在确认前断开。输入可能已经执行，也可能没有；客户端不能自动重发，应重新 follow 看屏幕。

follow 断开只结束这个观察者，终端继续存在；新的 attachmentId 不会重开 shell，也不会再投送 initialInput。

### 池与回收

满额时 create 返回：

```json
{"code": "terminal/limit-reached", "message": "Host terminal limit reached", "details": {"limit": 8}}
```

在途分配和清理失败的终端都占名额，清理成功才归还。有 follow 或 retain 时不回收；都没有时按引擎的 `unattendedTimeoutMs` 和连续空闲观察回收，`0` 表示不自动回收。依赖或配置失效时撤下能力；旧池清理没成功时不会发布新的空池。

## 外部 Agent 的 Remote 通道

`AgentBackendsApi` 与 `AgentChannel` 在 HTTP 载体上走桥路由，在 Remote 载体上走下面三个 Gateway 端点。三者都只认 `ctx.invocation.peer` 为未撤销的 owner，请求里的身份字段不算数；HTTP、WebSocket 与 Remote 共用插件生命周期内的同一个 hub（`agents/remote.js`）。

| 端点 | wire args | 返回值与副作用 | Dart 分类 |
|---|---|---|---|
| `agentBackends/call` | `{request:{op,...}}` | `{ok:true,result}` 或 `{ok:false,error:{code,message}}`；open、submit、cancel、权限/问题答复及会话控制 | 一次调用；混合读写，不重放 |
| `agentBackends/watch` | `{request:{key}}` | 首项 `{op:"attached",...snapshot,capabilities}`，之后为 `events` / `closed`；只 attach 已存在会话 | 流，不重放 |
| `agentBackends/image` | `{request:{key,id}}` | `{base64}`；只读会话已登记的图片 | 只读；Host 报 `RESPONSE_TOO_LARGE` 后可经 transfer 重读 |

命令校验在 `agents/commands.js`，与 WS 共用（含 `sessions` 与 `close`；`attach` 在 call 上只返回一次快照）。create 缺省目录是主机 home，`~` / `~/...` 由主机展开。Remote 客户端的 open 只执行一次，返回 key 后开 watch，以 watch 首快照作为 `AgentAttachment`，所以 open 与订阅之间的事件也在日志里；watch 失败时会话仍在主机上，之后 attach 即可，不再 open。close 先释放本客户端对该 key 的订阅，其他观察者仍收到 `closed`。断线不重发输入、不换后端。WS 的 `install-progress` 不变；Remote 的 install 只返回最终结果。

每个 watch 未消费的缓冲上限 4MiB，超出以 `watch-overflow` 结束该观察者，会话不受影响，客户端重新 attach。图片沿用 25MiB 原始字节上限，HTTP 与 Remote 共用读取函数；Dart 端在解码前后都核对上限。

`canReachAgentBackends` 只表示本地载体会路由，不表示远端已放行。外部 `ds-harness-remote` Host 要把这三个端点加入 allowlist（watch 归为流），旧 Host 的拒绝原样上抛。

## 外部 Agent 资源设置

owner 通过 WS 命令或 Remote `agentBackends/call` 发送 `{op:'settings'}`，返回 `{idleMinutes, maxLive, phone}`。写入时可带 `idleMinutes`（0、5、10、30、60）和 / 或 `maxLive`（1–8 的整数）；省略的字段保留，非法值返回 `bad-request`，不会部分写入另一字段。设置操作不检测后端，也不起 agent。

两个数值保存在该 host 数据目录的 `session-settings.json`，串行合并部分更新并在文件替换成功后生效；保存失败返回错误且保留旧策略。`phone` 由当前宿主启动标记计算，不写入配置。没有保存值时，手机默认 10 分钟 / 2 个会话，电脑默认 30 分钟 / 4 个会话。

新开会话在容量检查前加载保存的设置；调低 `maxLive` 不直接终止已有忙会话，后续打开仍按现有容量与空闲淘汰规则处理。非零空闲阈值用于既有每 60 秒一次的回收扫描；有观察者、运行中或等待动作的会话不因此被回收。

`idleMinutes:0` 表示会话一空闲且无人观察就关闭：保存该设置、新会话发布、后端事件或输入结算、最后一个观察者离开时立即应用，不等待扫描。尚未有观察者接入的会话也算无人观察；因此初始即空闲的会话会在第一次 attach 前关闭，该次 `open` 返回 `not-live`。异步能力读取期间，以及 unary open 与 Remote watch 之间，也不保留额外宽限；已关闭时沿用 `not-live`，不会自动重新打开或重发输入。关闭开始后立即从 live 列表移除，后端和暂存资源清理完成前仍占用容量。

## 外部 Agent 会话目录缓存

WS channel 的 `{op:'sessions',backend,cwd?,cached:true}` 按后端与 cwd 读取主机内存中最近一次成功的目录。命中时立即回 `{sessions}`，当前目录能力可读时同时在后台刷新；刷新成功后，向该请求所在的通道推送 `{op:'sessions',backend,cwd,sessions}`，推送一定在该请求的旧值回包之后。未给 cwd 或空字符串都表示所有项目，推送的 cwd 为 `null`；其他 cwd 保留请求原值，不做路径归一化。各后端、各 cwd 的缓存互不混用。

未命中时等待一次现读，只返回该结果；同一范围正在进行的缓存请求共用这次读取。命中后的并发刷新也共用正在进行的读取。刷新失败保留已有成功值，不发送成功推送；较早开始的查询晚于较新的成功查询结束时，不覆盖较新成功值。缓存只在当前 hub 生命周期内保留；删除自定义后端、变更 API Key、登录成功或安装结束会使该后端目录失效，失效前尚未完成的查询不能重新填回旧目录。后台查询也纳入 hub 的关闭等待；通道关闭只解除它对刷新结果的观察，不取消其他观察者共用的查询。

ACP 重新检测期间可能暂时没有 catalog。此时 cached 请求仍回同一范围的最近成功值，但不启动刷新、不等待全局检测，也不因能力恢复自动重试；之后的新请求可以重新刷新。若该范围从未有成功值，仍沿用无 catalog 时返回空数组的既有行为，不将该空数组写成一次成功缓存；这个结果不能证明真实历史为空。

省略 `cached` 仍每次现读。HTTP GET `/agent-backends/sessions` 与 Remote `agentBackends/call` 的 `sessions` 目前也保持现读；Remote watch 仍只接受已有 live key，不提供目录缓存推送。当前 Dart 客户端继续使用现有现读入口，WS 缓存字段不表示客户端已经接入刷新通知。

#### 不启动 agent 的历史预览

`{op:'preview',backend,sessionId,cwd?,limit?}` 从磁盘读一个已保存会话最近的历史：不启动 agent，不占活会话名额，也不进计费、回合状态和实时去重。`limit` 是正整数的事件预算，省略时由后端取 200；为了从一个完整回合开头给起，返回的事件可能略多于 `limit`。

```json
{"id":7,"op":"preview","backend":"claude","sessionId":"0b1c…","cwd":"/work/app","limit":200}
{"id":7,"ok":true,"result":{"events":[{"type":"user.message","id":"u1","text":"…"}],"hasEarlier":true}}
```

- 有内容：`{events,hasEarlier}`。事件和 attach 快照里的历史同一口径，图片只带描述（`id`、宽高、类型），预览期间取不到图片本体。预览只含主线，子代理的事件不在里面。
- 确认是空历史：`{"events":[],"hasEarlier":false}`。
- 这个会话读不出来（文件不在、过大、格式不认识）：`"result":null`。和空历史是两回事，客户端此时应直接恢复会话。
- 后端没有预览（ACP、DSH）：`unsupported`。`sessionId` 缺失、`limit` 不是正整数：`bad-request`。读文件出错：`failed`。

客户端拿到真正恢复出来的历史后，整体替换预览，不做合并。

## App 执行主机通道

本机 profile 启用上游 `@deepseek-ai/dsh-client-ui-exec-host` 套件，并将桥配置 `appExecHosts` 设为 `true`，才会把 App 保存的 SSH 电脑登记进上游 `execHosts`。桥默认不开启此通道；远程 DSH 仍沿用上游 SSH config provider。App 使用 `localConnectionProvider` 的 HTTP carrier，目标必须是 loopback；不会随当前选中的远程 DSH 连接发送手机主机列表。Android 与 OHOS 由 `app/lib/app.dart` 自动订阅 `app/lib/state/exec_host_bridge_state.dart` 的通道，iOS 不自动启用。通道随前台生命周期工作：进入 hidden/paused/detached 时关闭 WS 并收尾 App 持有的 SSH 作业，回前台重新握手、同步主机清单，不重放旧命令。OHOS 既有远程连接后台服务不为该通道保活；关闭 SSH 通道不证明远端进程已经退出。

`GET /dsh-go/v1/exec-hosts` 返回 `{v:1,enabled,available,connected,hosts}`。`enabled` 是本机通道配置，`available` 表示本机通道开启且上游注册表服务存在，`connected` 表示 App 通道在线；三者都不表示某台电脑已经连通。每台主机只包含 `id,name,host,port,user,hostKeyType,hostKeyFingerprint,handle`，以及已有的 `phase,error`。执行主机句柄为 `app-ssh-<saved-id>`。原有 `execHostOption/*` 接口负责选择电脑、浏览目录和写入会话工作目录，不增加另一套业务 RPC。

WS `/dsh-go/v1/exec-hosts/channel` 同时要求 Host owner 与 loopback TCP 来源，沿用当前 carrier 认证，不接受 query token。owner 被撤销、桥卸载或通道换代时关闭旧连接。服务器首先发送 `{v:1,type:"ready"}`；App 随后以 `{v:1,type:"hosts",hosts:[...]}` 发送上述七个保存字段，不发送密码、私钥、口令或 attach token。缺少已确认指纹的主机可出现在列表里，但连接前必须回到 App 确认；握手指纹改变时拒绝连接，不自动接受新指纹。

| 消息 | 方向 | 字段与语义 |
|---|---|---|
| `open` / `opened` | 桥→App / App→桥 | `id,hostId,command` / `id`；一个 id 对应一条 SSH exec 通道 |
| `stdin` / `stdout` / `stderr` | stdin 桥→App，其余反向 | `id,seq,data`；data 为 base64，每帧最多 32 KiB 原始字节，各流 seq 从 0 递增 |
| `ack` | 接收方→发送方 | `id,stream,seq`；每流只有一帧未确认，数据进入受背压约束的消费管道后确认 |
| `eof` / `cancel` | 桥→App | `id`；排空已接收输入后关闭 stdin / 取消当前通道，不重放命令 |
| `exit` | App→桥 | `id,code,signal`；stdout、stderr 排空及 SSH session 完成后报告；未知退出码为 null |
| `error` | App→桥 | `id,code,message`；只返回稳定代码与中性文字，不传原始凭据异常 |
| `status` | 桥→App | `hostId,phase,error?`；区分 connecting 与 preparing；SSH exec 打开不等于 daemon 已 ready |

stdin 的 ACK 允许早于整帧发完；发送方逐帧等待 ACK，使 SSH 上传与待处理输入保持有界。ACK 不表示远端进程已经读取。SSH EOF 在排空所有输入后发送，不消耗数据窗口额度。App 报告 SSH 原始退出信号名，桥在官方 subprocess 接缝将标准信号统一成 Node 的 `SIGTERM` 等名字，未知扩展信号保留为 null。

保存地址、用户、端口、指纹变化或删除主机时回收旧通道；断线、应用进入后台及 owner 撤销同样回收。重连只同步主机列表，不重放 open。取消只承诺回收 App 管理的 SSH 通道；不承诺远端自行脱离的后代进程终止。没有收到可观察的结束结果时调用失败，不能伪造 exit 0。上游 SSH provider 的受管 Node、daemon、协议与 hash 校验继续使用官方实现；桥只在该 provider 的公开 subprocess 服务作用域内提供 App 字节传输。

单纯修改显示名不取消正在运行的命令。rc.1 的注册表没有公开的原位改名接口，已有注册的名称在下次 App 通道或注册表服务重挂时刷新；保存列表仍立即使用新名称。更新密码或私钥沿用 App 既有 SSH 语义：下一次认证读取新凭据，已认证连接不因全局账号或模型设置变更而中断。

传输错误码为 `EXEC_HOST_APP_OFFLINE`、`EXEC_HOST_SSH_CONNECT_FAILED`、`EXEC_HOST_SSH_AUTH_FAILED`、`EXEC_HOST_SSH_HOST_KEY_UNTRUSTED`、`EXEC_HOST_SSH_HOST_KEY_CHANGED`、`EXEC_HOST_SSH_CHANNEL_CLOSED`、`EXEC_HOST_SSH_HOST_REMOVED`。上游引导阶段保留自己的错误码。App 的 `execHostBridgeStatusProvider` 按 saved SSH id 提供阶段；最终选择或浏览是否成功仍以上游 RPC 结果为准。

## 外部 Agent 图片

外部后端通道 `/dsh-go/v1/agent-backends/channel` 沿用 owner 鉴权和 `{id,ok,result|error}` 请求回执。图片通过既有 `submit` 传入；纯文字请求的格式和语义不变。

```json
{
  "id": 7,
  "op": "submit",
  "key": "codex/session-id",
  "input": {
    "text": "请描述图片",
    "clientMessageId": "message-id",
    "images": [{"mediaType": "image/png", "base64": "<标准 base64>", "name": "picture.png"}]
  }
}
```

`images` 可省略或为空数组；非空时必须有后端的 `images` 能力。每项的 `mediaType` 与实际图片格式一致，`name` 可省略，最多 256 个字符；base64 使用标准字母表和补齐，不接受 data URL。主机从 PNG/JPEG/GIF/WebP 头部读取宽高，检查 `images.limits` 的类型、数量、单图与总字节、单边与总像素限制。此检查不等于完整解码，不会缩放或修复图片，也不会使用来端提供的主机路径或尺寸。

`open` / `attach` / `capabilities` 返回的 `images` 是桥上的有效限制：单图和一次输入的图片总字节各取后端限额与 **2 MiB** 的较小者，其他限额仍来自后端。2 MiB 是桥的单帧 base64 传输预算，不是后端原始限额。完整 JSON 请求仍受既有 **4 MiB UTF-8** 帧限制，文字、JSON 转义和元数据也计入；客户端必须在发送前控制帧大小。超限不分块、不重发。

主机将已接纳的图片暂存在私有临时目录，并交给后端真实 `ImageRef`。断开通道只 detach，不清除仍可能被后端读取的文件。后端同时返回 `accepted:false`、`dropped:true` 时立即清理该次图片；已接纳或结果不明的文件保留到会话关闭或后端结束。图片仅在该主机进程的 live session 生命周期内有效，不承诺跨主机重启保存。主机被强制结束时，本实现不能运行清理；遗留临时目录是否以及何时回收取决于环境，不提供自动回收保证。

负回执未带 `dropped:true` 时，主机不能确认输入从未执行，按 `submission-unknown` 错误返回，并把 `input.delivery` 和可查询回执记成 `unknown`，与调用抛错的处理一致。同一 live 实例内重投相同 `clientMessageId` 和内容会得到已有结果，不会再次调用后端；关闭后重建实例不延续这份去重记录。主机不按错误文案猜测是否执行，也不自动重发。

事件里的图片（输入的回显、助手消息、工具结果）一律是 `{id,width,height,mediaType?,name?}` 描述，不含路径或图片数据；字节用 `GET/HEAD /dsh-go/v1/agent-backends/image?key=&id=` 读取（会话已结束或 ID 不在该会话最近记录的 200 张图里为 404 `not-live` / `not-found`，超过 25 MiB 为 413 `too-large`）。后端回显输入时没带图片（ACP）的，桥用该次 `clientMessageId` 对应的已暂存图片补上描述；接纳回执本身不会生成用户消息。

图片输入格式错误为 `bad-image`，类型或能力不支持为 `unsupported`，数量或尺寸超限为 `image-limit`，字节超限为 `image-too-large`。这些拒绝都在占用 `clientMessageId` 和调用后端之前发生；暂存失败或会话在暂存期间关闭则以 `accepted:false` 回执结束，同样不调用后端。

## 外部 Agent 后端检测

`list` 可带 `only:[backendId,...]`，仍返回全部后端行，但只有点名的后端会触发检测；不带 `only` 保持既有全后端检测行为。`only:[]` 不触发任何检测。点名后端仍沿用 30 秒、同 cwd/语言的检测缓存，`refresh:true` 只强制刷新点名项。未点名项保留最近一次检测结果，即使该结果已超出 TTL 或来自之前的 cwd/语言，也不会为了这次 list 启动它的命令。

从未检测过且本次未点名的行带 `unknown:true`，省略 `installed` 和 `install`；这表示未检测，不能当成未安装。已检测行沿用原结果字段，不带 `unknown`。未知行不占检测缓存，因此以后点名它或省略 `only` 仍会执行首次检测。`auth:'unknown'` 只表示认证状态未知，与此字段不同。

已安装 ACP 的行带 `resumable:true`，表示其 catalog 可以接受会话列表请求；这不保证 agent 支持 `session/list`，不支持时返回空列表。首次列会话时才探测此能力；普通 detect 只查命令及可选版本，不启动 ACP 会话。并发检测暂时清理 catalog 不改变未点名行上次已安装的结果。

HTTP `GET/HEAD /dsh-go/v1/agent-backends` 使用单个 `only` 查询值编码 JSON 数组，例如 `only=["codex"]`、`only=[]`（实际 URL 应编码查询值），与 channel/Remote 的数组语义相同。`only` 必须是非空后端 ID 字符串组成的数组（数组本身可空），ID 沿用 128 字符上限；类型不符或 HTTP JSON 解析失败报 `bad-request`（HTTP 400），不启动任何检测。省略该参数与空数组不同。

## 外部 Agent 安装

未安装且当前宿主支持安装的后端，其列表行带 `install:{kind,version}`。`install` 命令接受 `backend`；安装进度仍为 `{op:'install-progress',backend,requestId,stage,...}`，最终结果为 `{ok:true}` 或 `{ok:false,tail}`，与通道自身的请求回执分开。相同后端的并发请求共享一次安装和各自的进度订阅，不同后端有独立任务；关闭中枢会取消并等待所有安装任务结算。

| 后端 | 安装范围 | 版本 |
|---|---|---|
| Claude | agents 数据目录内的 Claude Agent SDK，沿用 npm/pnpm 选择 | vendor 公布的 SDK 版本 |
| Codex | `npm install --global @openai/codex`，包含 optional 平台包 | 0.177.4 |
| Pi | 同一次 npm global 安装 Pi 和 pi-acp | `@earendil-works/pi-coding-agent` 1.10.0、`pi-acp` 0.0.36 |
| agy | Linux x64/arm64 上照官方 `install.sh` 装发布版，放到 `/usr/local/bin/agy` | `latest`（由发布清单决定） |

全局 npm 沿用宿主 prefix、registry、HOME、PATH 和代理环境，不改写用户环境或认证配置。手机 rootfs 的 prefix 是 `/usr/local`，该目录已在启动 PATH；新增包与命令会跨 APK 引擎升级保留，完整重置 rootfs 仍会丢失。只有公共默认 registry 的明确下载失败允许一次 npmmirror 下载尝试；各包作用域的私有 registry、鉴权或 lifecycle 错误不切源。Codex 不省略 optional 依赖。

安装命令成功后再探测一次该后端，探测到才算装好；安装结束会清掉该后端的检测缓存。

agy 不用 curl 和 bash（手机 rootfs 没有 curl），由桥用 Node 照官方 `install.sh` 的 Linux 分支做：按 `linux_{amd64|arm64}`（有 musl 加载器时加 `_musl`）取发布清单 `https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/<platform>.json`，读 `version`、`url`、`sha512`；把包流式下到临时目录，SHA-512 与清单不符就失败、什么都不装；`.tar.gz` 用系统 `tar` 只取出 `antigravity`，在 `/usr/local/bin` 里写临时文件、设 755 后改名为 `agy`。下载失败不换来源，临时目录无论成败都删掉，取消会中止下载。官方脚本最后的 `agy install`（往 shell 配置加 PATH、清理旧别名）不跑，`/usr/local/bin` 已在 PATH。下载用进程的 `fetch`：桥在 DSH 进程里，跟随 DSH 启动时按环境（含 `$DSH_HOME/.env`）装好的代理；独立 agent-host 要设 `NODE_USE_ENV_PROXY=1` 才认 `HTTP(S)_PROXY`。

安装成功不等于已登录、沙箱可用或模型请求成功。安装器不自动 open、login、submit，不改 backend/host，不修改用户模型或权限选择。PRoot/tawcroot 中原生二进制、Pi 后续工具下载和真实登录仍需单独验证。

## 外部 Agent 主机登录

`auth` 带 `backend` 时登录宿主上的 CLI，不需要会话；带 `key` 时仍是会话自己的登录。

- Codex：`{op:'auth',backend:'codex',action:'status'}` 跑 `codex login status`，回 `auth:'ok'|'missing'|'unknown'`；环境里有 `OPENAI_API_KEY` / `CODEX_API_KEY` 算 `ok`。`action:'login'` 在未登录时启动一次 `codex login --device-auth`，立即回 `{loginId,state:'starting'}`；之后用 `status` + `loginId` 轮询，识别出官方提示后为 `state:'waiting'`，带 `url`（只会是 `https://auth.openai.com/codex/device`）和 `code`。结束时 `state` 为 `completed`、`failed`、`cancelled` 或 `timed-out`（15 分钟），完成后清掉 Codex 的检测缓存。已登录时 `login` 报 `auth-already-signed-in`（设备登录会先清掉现有登录）；同时只有一个登录，第二个报 `auth-busy`。`cancel` + `loginId` 结束这次登录。
- agy：`status` 跑 `agy login --status`，退出码 0 回 `auth:'ok'`，其他退出码回 `'missing'`，被杀或起不来回 `'unknown'`；视图是 `{method:'paste-code',command:'agy acp --login',login:true}`（`command` 是终端里登录的命令）。`login` 启动 `agy login --no-browser`，等它打出第一行链接后回 `{loginId,state:'waiting',url,input:'code'}`，不带 `code`；链接必须以 `https://accounts.google.com/` 开头，否则结束这次登录，`state:'failed'`、`error:'auth-output-unsupported'`。App 在系统浏览器里打开链接，用户登录后把 `https://antigravity.google/oauth-callback` 页上的授权码（或整条回调网址）带回来，发 `{op:'auth',backend:'acp:agy',action:'submit',loginId,code}`：`code` 去掉首尾空白后须是一行可打印 ASCII、不到 4 KB，否则报 `bad-request`；桥把它加换行写进 agy 的 stdin，等 agy 退出后回结果：退出码 0 为 `completed`，否则 `failed`，带清理过的最后 20 行 `tail`（其中的授权码换成 `[redacted]`）。一次登录只收一个码，答错要重新 `login`；已经结束的登录 `submit` 直接回它的结果。不登出现有账号，也不查是否已登录。`cancel` + `loginId` 杀掉 agy 进程；面板重开时 `status` 不带 `loginId` 会带回进行中的登录（含 `url`）。超时、忙碌、完成后清检测缓存与 Codex 相同。
- Claude Code：和 agy 同一套 `paste-code` 流程。`status` 跑 `claude auth status`（退出码 0 是已登录），`login` 启动 `claude auth login`，链接必须在 `claude.com`、`claude.ai` 或 `platform.claude.com` 上；用户把回调页上的授权码带回来，`submit` 写进 stdin。主机 PATH 上没有 `claude` 时，用已安装的 Claude SDK 自带的运行时（`claude-sdk/node_modules/@anthropic-ai/claude-agent-sdk-<平台>-<架构>/claude`）；两者都没有报 `not-installed`。
- pi：见「pi 主机登录与兼容端点」一节，同一个 `auth` op，`method:'providers'`。
- 链接、验证码和授权码只在内存里，不进会话日志、事件或安装进度。

## 外部 Agent API Key

Claude Code 和 Codex 可以不登录账号，改用 API Key（官方，或兼容的第三方地址）；`acp:agy` 支持向子进程提供官方 Gemini Key。owner 在 Agent channel 发：

| op | 输入 | result |
|---|---|---|
| `api-keys` | `backend:'claude'\|'codex'\|'acp:agy'` | `{backend,active:id\|null,keys:[{id,name,baseUrl?,model?,keyTail?}]}` |
| `api-key-save` | `backend,name,key,baseUrl?,model?` | 同上；保存后即为 `active`；Claude/Codex 仍必填 `baseUrl` |
| `api-key-use` | `backend,keyId:id\|null` | 同上；`null` 解除主机 Key 覆盖，使用 CLI 自身环境和登录 |
| `api-key-remove` | `backend,keyId` | 同上 |

参数叫 `keyId` 不叫 `id`：`id` 是 channel 请求自己的。Claude/Codex 的 Key 是 dsh-TUI 的中转渠道：该后端数据目录下 `channels.json` 的一行（`id` 由 `name` 派生，同名覆盖），Key 本身写进 DSH 凭据库 `~/.dsh/.credentials.yaml`（0600，引用名 `CHANNEL_DSH_GO_<后端>_<ID>_TOKEN`，不与 dsh-TUI 自己的渠道共用）。后端每次起进程都读当前渠道，所以只影响之后新开的会话，已开会话保持原样；没有当前渠道时 CLI 用自己的账号登录。切换时清掉记住的模型：Claude Code 的模型写进渠道 env（`ANTHROPIC_MODEL` 与各档位、`CLAUDE_CODE_SUBAGENT_MODEL`），Codex 的写进记住的模型并列进模型表。

`acp:agy` 在旧 `api-keys` op 下只用 `name/key`，忽略 `baseUrl/model`。它的 `backends/acp-agy/api-keys.json`（新文件 0600）仅存 `active` 与 `{id,name,tokenRef}`，不使用中转渠道或模型配置；Key 同样存 DSH 凭据库，引用前缀为 `CHANNEL_DSH_GO_ACP_AGY_`。新 ACP 会话和目录查询进程在启动时通过动态 `spec.env` Proxy 读取所选 Key，注入 `GEMINI_API_KEY`（模型渠道自定义地址或网关模式下同时注入 `GOOGLE_GEMINI_BASE_URL`）；已有进程保持启动环境。无 active 时保留父进程的 `GEMINI_API_KEY`，所以解除覆盖不等于强制账号登录；已选凭据不可用时拒绝启动；解除覆盖或删掉当前 Key 时同步清理 `backends/acp-agy/agy-auth.json` 中 `methodId === 'gemini-api-key'` 的残态，避免回退官方 OAuth 触发 `agy-key-missing`。

Key 只上行一次：回执、后端列表和日志都只有末四位 `keyTail`。后端列表的 `claude` / `codex` / `acp:agy` 行在有当前 Key 时带 `apiKey:{id,name}`，所有后端行同时带 `activeChannel:{id,name,transport,protocol,host}|null` 与独立探测的本地 `oauth:'ok'|'missing'|'unknown'`，列表不读凭据库。Claude/Codex 直连地址按适配器规则校验（https，仅 localhost 可 http；不带账号、查询、片段或像 Key 的路径段），不合格报 `api-key-url-invalid`；Key 须为可打印 ASCII，否则 `api-key-invalid`；写不进去报 `api-key-store-failed`；没有该 Key 报 `unknown-api-key`；其他后端报 `unsupported`。

## pi 主机登录与兼容端点

pi（`acp:pi`）的 `pi auth login` 一定要交互终端，所以桥不跑 CLI，而是用随桥分发的 `lib/agents/pi-auth.js` 起一个 `node` 子进程：从 PATH 上 `pi` 的真实位置（Linux/手机上是 npm 全局 bin 的符号链接，解析到 `…/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js`；Windows 上是 `pi.cmd` 旁边的同一路径）往上找到 `@earendil-works/pi-coding-agent` 包，导入它的 SDK（`ModelRuntime`），做和 CLI 一样的调用：`login(provider, type, interaction, {getDeviceId})`，成功后按 CLI 的做法刷新该提供方的模型目录（15 秒上限）。代理照 CLI 读 `settings.json` 的 `httpProxy`。凭据由 pi 自己写进 `<agent 目录>/auth.json`（`PI_CODING_AGENT_DIR`，默认 `~/.pi/agent`）。PATH 上没有 `pi` 报 `not-installed`；有 `pi` 但找不到 SDK 包（比如独立二进制）时 `auth:'unknown'`、`providers:[]`，`login` 报 `auth-command-failed`。

请求（`backend:'acp:pi'`）：

| action | 其他字段 | 说明 |
|---|---|---|
| `status` | `loginId?` | 重新列提供方；不带 `loginId` 时若有进行中的登录也一并带回 |
| `login` | `provider`, `type?:'oauth'\|'api_key'` | 默认：有账号登录用 `oauth`，否则 `api_key`；同时只能一个，第二个报 `auth-busy`；不认识的 `provider` 报 `unknown-provider`，不提供该方式报 `bad-request` |
| `submit` | `loginId`, `code` | 回答当前 `prompt`：`select` 发选项 `id`（不在选项里报 `bad-request`），其他类型发文本（可为空串，不超过 16 KB）；没有待答的 `prompt` 报 `bad-request` |
| `cancel` | `loginId` | 结束这次登录（先让 SDK 自己取消，5 秒不退再杀进程组） |
| `logout` | `provider` | 删掉 pi 存的该提供方凭据；环境变量和 models.json 不动；失败报 `auth-command-failed` |

每个回复都是视图 V：

```json
{
  "backend": "acp:pi", "method": "providers", "command": "pi auth login", "login": true,
  "auth": "missing",
  "providers": [
    {"id": "anthropic", "name": "Anthropic", "signIn": "Anthropic (Claude Pro/Max)", "subscription": true, "apiKey": "Anthropic API key", "state": "missing"},
    {"id": "deepseek", "name": "DeepSeek", "apiKey": "DeepSeek API key", "state": "ready", "via": "api_key", "source": "DEEPSEEK_API_KEY"},
    {"id": "openai-codex", "name": "OpenAI Codex", "signIn": "OpenAI (ChatGPT Plus/Pro)", "subscription": true, "state": "missing"}
  ]
}
```

- `auth`：有任一提供方就绪为 `ready`（桥自己加的兼容端点也算），都没有为 `missing`，SDK 载入不了为 `unknown`。
- `providers` 只列有账号登录或可交互填 Key 的提供方；`signIn` 是账号登录的名字（SDK 的 `loginLabel`，没有就用它的 `name`），`apiKey` 是填 Key 的名字；`source` 是 pi 报的来源：`stored`（auth.json）、环境变量名、`models_json_key` 等。桥自己的 `dsh-go-*` 端点不在这里，在 `api-keys` 里。
- 登录中再带 `loginId, provider, state:'waiting'`，以及当前适用的：`url`（要打开的页面，只给 https）、`code`（设备码）、`message`（提供方最新的说明/进度，纯文本）、`prompt`（`{type:'text'|'secret'|'select'|'code', message, placeholder?, options?:[{id,label,description?}]}`，SDK 的 `manual_code` 记作 `code`）。结束态 `done`、`failed`（带清理过的 `error`）、`cancelled`；超时（15 分钟）算 `failed`。`login` 和 `submit` 都等到下一步（新的 `prompt`、要打开的页面或设备码）或结束才回，不需要轮询；设备码页面上完成授权后用 `status` + `loginId` 查结果。
- SDK 给的浏览器 / 无头二选一（如 Anthropic、OpenAI Codex）原样作为 `select` 交给 App，桥不替用户选；浏览器方式的回调服务在主机本地，手机到不了时，用户把浏览器地址栏里的最终网址（或页面给的码）粘回来，作为 `code` 类 `prompt` 的回答。回调先到时这个 `prompt` 会消失、登录直接结束。
- 用户填的 Key 和粘贴的码不进视图、日志或 `error`；设备码只在视图里给用户看。`error` 里出现它们时换成 `[redacted]`。

示例（真实 pi 1.10.0，Key 是假的）：

```json
{"op":"auth","backend":"acp:pi","action":"login","provider":"deepseek"}
→ {…V, "loginId":"6a0b…","provider":"deepseek","state":"waiting","prompt":{"type":"secret","message":"Enter DeepSeek API key"}}
{"op":"auth","backend":"acp:pi","action":"submit","loginId":"6a0b…","code":"sk-…"}
→ {…V, "auth":"ready","loginId":"6a0b…","provider":"deepseek","state":"done"}   // deepseek 行变成 state:'ready', via:'api_key', source:'stored'

{"op":"auth","backend":"acp:pi","action":"login","provider":"openai-codex"}
→ {…V, "state":"waiting","prompt":{"type":"select","message":"Select OpenAI Codex login method:","options":[{"id":"browser","label":"Browser login (default)"},{"id":"device_code","label":"Device code login (headless)"}]}}
{"op":"auth","backend":"acp:pi","action":"submit","loginId":"…","code":"device_code"}
→ {…V, "state":"waiting","url":"https://auth.openai.com/codex/device","code":"2FIV-OHR70"}

{"op":"auth","backend":"acp:pi","action":"submit","loginId":"…","code":"browser"}   // Anthropic 选浏览器
→ {…V, "state":"waiting","url":"https://claude.ai/oauth/authorize?…","message":"Complete login in your browser. If the browser is on another machine, paste the final redirect URL here.","prompt":{"type":"code","message":"Complete login in your browser, or paste the authorization code / redirect URL here:","placeholder":"http://localhost:53692/callback"}}
```

兼容端点走 `api-keys` 系列 op：

| op | 输入 | result |
|---|---|---|
| `api-keys` | `backend:'acp:pi'` | `{backend,active:null,keys:[{id,name,baseUrl,model,keyTail,api}]}`（`model` 是模型 id 用 `, ` 连起来） |
| `api-key-save` | `name,baseUrl,key,model,api?` | 同上；`model` 必填，一个或逗号分隔的几个；`api` 默认 `openai-completions` |
| `api-key-remove` | `keyId` | 同上 |
| `api-key-use` | | `unsupported`（pi 每个会话自己选模型，没有「当前 Key」） |

端点写进 pi 自己的 `<agent 目录>/models.json`，提供方 id 是 `dsh-go-<由 name 派生的 id>`（同名覆盖），只列、只删这个前缀的；文件里其他内容按 pi 的读法解析（允许 BOM、`//` 注释、结尾逗号）后原样保留含义（注释不保留），临时文件改名写入、0600；文件不是合法 JSON 报 `api-key-store-failed`，不覆盖。删到最后什么都不剩时把文件删掉。`api` 可选值（pi 的 models-configuration.md 为兼容端点列的协议）：`openai-completions`（OpenAI Chat Completions，`/chat/completions`，多数中转、Ollama、vLLM 用这个）、`openai-responses`（OpenAI Responses API）、`anthropic-messages`（Anthropic Messages API）、`google-generative-ai`（Gemini API）。Key 里的 `$` 和 `!` 会被 pi 当成环境变量和命令引用，写入时转义成 `$$`、`$!`。地址、Key 的校验和错误码与 Claude/Codex 相同。

```json
{"op":"api-key-save","backend":"acp:pi","name":"My Relay","baseUrl":"https://relay.example.com/v1","key":"sk-…","model":"deepseek-chat, deepseek-reasoner","api":"anthropic-messages"}
→ {"backend":"acp:pi","active":null,"keys":[{"id":"my-relay","name":"My Relay","baseUrl":"https://relay.example.com/v1","model":"deepseek-chat, deepseek-reasoner","keyTail":"wxyz","api":"anthropic-messages"}]}
```

models.json 里写成：

```json
{"providers":{"dsh-go-my-relay":{"name":"My Relay","baseUrl":"https://relay.example.com/v1","api":"anthropic-messages","apiKey":"sk-…","models":[{"id":"deepseek-chat"},{"id":"deepseek-reasoner"}]}}}
```

后端列表里 `acp:pi` 行带 `loginInSession:false`：pi-acp 会话内的登录只有「在终端里启动 pi」，App 做不到，`/login` 改开主机登录页。`acp:pi` 不进 `apiKey:{id,name}`（没有当前 Key）。

## 外部 Agent 模型渠道

一个 API Key 只填一次，交给能用它的各个 Agent（覆盖 `claude`、`codex`、`acp:agy`、`acp:pi`、`acp:gemini`、`acp:opencode`、`acp:qwen` 以及全部自定义 `acp:custom-*`）。主机上有一份渠道登记（`<数据根>/model-channels.json`，0600，临时文件改名写入）：每个渠道有 `id`、`name`、按协议分的地址 `endpoints`、模型 id 列表 `models`，可选 `note`、`modelSlots`（`default`/`opus`/`sonnet`/`haiku`/`fast`/`subagent`）、`authHeader`（`auto|bearer|x-api-key|x-goog-api-key`）、`headers`、`extraEnv`、`transport`（`gateway|direct`，缺省 `direct`）、`fallbackIds`、`piProvider` 与 `dsh`（App 同步给 DSH 引擎的路由标记），以及非原生存储 ACP 后端的 `bindings`。渠道 Key 存 DSH 凭据库，按 `dataRoot` 哈希前缀隔离（`CHANNEL_DSH_GO_CH_<HASH8>_<ID>_TOKEN`，读取时向后兼容旧 `CHANNEL_DSH_GO_CHANNEL_<ID>_TOKEN`），避免 Bridge 与独立 `agent-host` 互踩；回执只有末四位 `keyTail`。

协议：`anthropic`（Anthropic Messages）、`openai`（OpenAI Chat Completions）、`responses`（OpenAI Responses）、`gemini`（Gemini API）。空地址 `''` 在直连模式下允许用于 `gemini`（Google 官方），在 `transport:'gateway'` 下允许用于全部四种协议（分别默认对应各官方基址），且网关模式额外放行私有局域网 HTTP（`10.*`/`192.168.*`/`172.16-31.*`/`[::1]`/`*.local`），公网 HTTP 仍报 `api-key-url-invalid`。

| op | 输入 | result |
|---|---|---|
| `channels` | | `{channels:[C],targets:[T],gateway:G}` |
| `channel-save` | `channelId?,name,endpoints,models?,key?,piProvider?,note?,modelSlots?,authHeader?,headers?,extraEnv?,transport?,fallbackIds?` | `{channel:C}`；无 `channelId` 新建（必须带 `key`），有则编辑：字段整体替换，不带 `key` 保留原 Key |
| `channel-use` | `channelId:id\|null,backend,on?:boolean,restartLive?:boolean` | `{channel?:C,channels:[C],targets:[T],gateway:G,hotSwitched:boolean,restartRequired:boolean,closedLive:number}`；`channelId:null` 表示切回官方 OAuth |
| `channel-remove` | `channelId` | `{}` |
| `channel-dsh` | `channelId,route:string\|null` | `{channel:C}` |
| `channel-models` | `endpoints?,key?,channelId?,authHeader?,headers?` | `{models:[id]}`：主机拿地址与 Key 查询上游模型列表；省略 `endpoints` 或 `key` 时从 `channelId` 读取；尊重 `authHeader` 与 `headers`；不跟随重定向、不改存储 |
| `channel-test` | `channelId?,protocol?,baseUrl?,key?,model?,authHeader?,headers?,probe?:'auto'\|'models'\|'chat'` | `{ok,status,latencyMs,method,protocol,modelCount,models,error,hint}`；不泄露 Key |
| `gateway-status` | | `G = {running,host,port,routes:[{backend,channelId,channelName,upstreamProtocol,translated,requests,failovers,lastError,lastLatencyMs}]}` |

渠道 id 字段叫 `channelId`，不叫 `id`：`id` 是 Agent channel 请求自己的。

- `C = {id,name,endpoints:{anthropic?,openai?,responses?,gemini?},models:[string],keyTail,piProvider?,dsh?,note?,modelSlots?,authHeader?,headers?,extraEnv?,transport?,fallbackIds?,hasKey?,fits:[backend],uses:[backend]}`（空/默认可选字段在视图中省略以兼容旧客户端；缺 Key 时显式带 `hasKey:false`）。
- `T = {backend,label,installed,mode:'one'|'many',active:id|null,account,oauth:'ok'|'missing'|'unknown',oauthDetail?,nativeProtocol,gatewayActive,liveCount}`，覆盖当前已注册的全部内置后端与自定义 `acp:custom-*`。`oauth` 独立只读探测各 CLI 本地凭据文件（`claude`/`codex`/`acp:pi`/`acp:gemini`/`acp:qwen`/`acp:opencode`；`acp:agy` 缺缓存态时为 `unknown`），不因第三方渠道激活而被屏蔽。列出渠道不启动任何 Agent 或网关。

`fits`（哪些 Agent 能用）由 `transport` 与协议决定：
- `transport:'gateway'`：只要渠道含至少一个端点，全部单路由后端及自定义 ACP 均可跨协议接入本地回环网关（`http://127.0.0.1:<port>/gw/<slug>` + 回环令牌）；`acp:pi` 还需至少一个模型 id（`models` 或 `modelSlots.default`）。
- `transport:'direct'`（缺省）：`claude` 要 `anthropic`，`codex` 要 `responses`，`acp:agy` 与 `acp:gemini` 要 `gemini`（空串表官方，非空表自定义基址），`acp:qwen` 要 `openai`，`acp:opencode` 与 `acp:custom-*` 有任一端点即可；`acp:pi` 优先保留 `auth.json` 中已有 OAuth（有 OAuth 且带端点与模型时改写 `models.json`，纯 `piProvider` 写入前备份至 DSH 凭据库并在解绑时恢复与清除）。

`channel-use` 生效与热切语义：
- `claude` / `codex` / `acp:agy`：切换渠道时清理同一后端下其他托管渠道的残留行与孤儿 tokenRef。Claude 将 6 槽 `modelSlots` 分别映射至 `ANTHROPIC_MODEL`、`ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU,FABLE}_MODEL`、`CLAUDE_CODE_SUBAGENT_MODEL`，直连模式同时将 `headers` 写入 `ANTHROPIC_CUSTOM_HEADERS`；网关模式下原生存储只写入回环地址与回环令牌，且每次开新会话前自动同步主机重启后的新回环端口与令牌。
- `acp:pi`（`mode:'many'`）：网关模式下只往 `models.json` 写入回环地址（独立路由 `acp:pi:<channelId>`）与回环令牌，绝不把真 Key 落盘，也不碰 `auth.json`。
- `acp:gemini` / `acp:opencode` / `acp:qwen` / `acp:custom-*`：通过动态 `spec.env` Proxy（与 `acp:qwen` 动态 `spec.args` `--auth-type openai`）及 `<数据根>/channel-homes/<slug>/`（0700）隔离配置注入，不改写用户本机 OAuth 凭据；`acp:gemini` 同时 unset 冲突父变量 `GOOGLE_API_KEY` / `GOOGLE_GENAI_USE_VERTEXAI`；`acp:opencode` 使用自定义 provider ID `dsh-go-<id>` 与 `{env:DSH_GO_OPENCODE_API_KEY}` 引用避免明文落盘与内置 OAuth 劫持；`acp:custom-*` 以不可枚举 `env` getter 保持 `Object.keys(spec)` 契约不变。
- 热切与重启：当 `backend` 已有 live 会话时，若这些会话均经由网关启动且切后仍走网关（非 `acp:pi`），直接刷新网关路由并回报 `hotSwitched:true, restartRequired:false, closedLive:0`；否则当 `restartLive:true` 时关闭该后端全部 live 会话并回报 `closedLive:n`，未设 `restartLive` 时回报 `restartRequired:true`。

改 Key、地址、模型或传输模式会重新应用至所有在用 Agent（不再适合的撤掉）并通知网关清冷却；删除渠道先从所有 Agent 撤掉并清理其他渠道对它的 `fallbackIds` 引用。`api-keys` 系列旧 op 照常工作，列出渠道时自动收编未登记的旧行（忽略指向 `127.0.0.1/gw/` 的网关行）。

错误码：`unknown-channel`；`models-unavailable`（`channel-models` 没问到列表）；`channel-unfit`（该 Agent 用不了）；`gateway-unavailable`；`not-installed`（走 pi 登录但 pi 没装）；地址、Key 校验及其余错误码同 `api-key-save`（`bad-request`、`api-key-invalid`、`api-key-url-invalid`、`api-key-store-failed`）；重名报 `bad-request`。

```json
{"op":"channel-save","name":"DeepSeek","endpoints":{"anthropic":"https://api.deepseek.com/anthropic","openai":"https://api.deepseek.com"},"models":["deepseek-chat"],"transport":"gateway","key":"sk-…"}
→ {"channel":{"id":"deepseek","name":"DeepSeek","endpoints":{"anthropic":"https://api.deepseek.com/anthropic","openai":"https://api.deepseek.com"},"models":["deepseek-chat"],"keyTail":"wxyz","transport":"gateway","fits":["claude","codex","acp:agy","acp:pi","acp:gemini","acp:opencode","acp:qwen"],"uses":[]}}
{"op":"channel-use","channelId":"deepseek","backend":"claude","on":true}
→ {"channel":{…,"uses":["claude"]},"channels":[…],"targets":[…],"gateway":{"running":true,"host":"127.0.0.1","port":43210,"routes":[]},"hotSwitched":false,"restartRequired":false,"closedLive":0}
{"op":"channel-use","channelId":null,"backend":"claude","restartLive":true}
→ {"channels":[…],"targets":[…],"gateway":{…},"hotSwitched":false,"restartRequired":false,"closedLive":1}
```

## 外部 Agent 文件附件

App 给一个 live 会话发文件：`{op:'put-file', key, name, data}`，`data` 是 base64。文件写进该会话 cwd 下的 `.dsh-go/uploads/`（首次会在 `.dsh-go/` 放一个内容为 `*` 的 `.gitignore`），回 `{path}`；App 在消息末尾按行附上 `Attached file: <path>`，agent 按路径读。

- `name` 只取最后一段路径、去掉控制字符，所以写入位置只会在这个目录里；不是文件名的报 `bad-request`。同名文件在扩展名前加 `-2`、`-3`…。
- channel 一帧最多 4 MiB，大文件分块：除最后一块外都带 `more:true`，首块的回执是 `{upload}`，后续块带上这个 `upload`；最后一块（不带 `more`）才把文件改名到位并回 `{path}`。`upload` 不存在报 `not-found`。
- 主机不限文件大小（App 选文件时有自己的上限）。会话结束时没传完的删掉。

## 外部 Agent 调用 DSH

DSH 桥在 sessionController 可用时将回环端点的 `{url,token}` 以私有文件、临时写入后 rename 的方式发布到 `$DSH_HOME/dsh-go/ask.json`（默认 `~/.dsh/dsh-go/ask.json`）。agent-host 只在开新 agent 进程时读取；不可用则不借出工具。桥自己的 hub 不读此文件，开会话时直接借出同一端点。请求使用 Bearer 与 `{prompt,sessionId?,key,cwd}`；key 是公开 hub key 在当前 host 生命周期内的稳定 MCP 标识；首次打开成功后绑定，关闭再恢复时复用，端点不再根据 agent 生命周期返回410。

`ask_dsh` 单次默认等 150 秒，到点正常返回 `{sessionId,reason:'still-running',text:''}`，MCP 不标 `isError`，提示用该 `session_id` 和空 prompt 再次等待，DSH 继续执行。DSH 桥按该稳定 key 保留未完成问题的 `{sessionId,cursor,requestId}`；空 prompt 命中同一会话时沿原 cursor 续等，并用本次 wait 的游标作为 `throughSeq` 检查 `turn/end`，收到 `idle` / `failed` 后清记录，因此两次调用间已完成的回答仍可读取。真正的 MCP 取消或 HTTP 断开沿现有流程撤回该 requestId 的排队项，找不到则取消会话；自己的等待上限不进入此取消流程。

## 外部 Agent 会话状态与批量关闭

`GET /dsh-go/v1/agent-backends` 与 `list` 的每个 live 项新增：

- `lastActive`：毫秒时间戳，沿用主机记录的最近事件、输入、attach 或 detach 活动时间。
- `clients`：当前挂着的观察者数量；断线或 detach 后减少。
- `startedAt`：本次 live 实例在后端 open 返回后建立时的毫秒时间戳。同一 live 重连保持不变，关闭再恢复会得到新的时间；它不是历史会话的创建时间。

`{op:'close-all', backend?}` 关闭调用开始时匹配的全部 live 会话，包括正在运行或仍有观察者的会话，等待它们原有的关闭流程完成后回 `{closed:n}`。省略 backend 表示全部后端；指定 backend 只匹配该后端，无匹配项回0。非字符串、空字符串或超过128字符的 backend 回 `bad-request`，不会退化为关闭全部。并发后续打开的会话不属于本次集合。

已有观察者沿用 `{op:'closed', key, reason:'closed'}` 通知，已有 `close {key}` 行为不变。该命令经现有 WS 与 Remote call 共用的命令入口执行，确认界面由调用方提供。

## 外部 Agent 排队消息

Claude 和 Codex 自己排队：回合进行中收到的 `followup` / `steer` 交给后端，后端用 `pending.changed` 事件（`{type:'pending.changed',items:[{id,text,placement}],claimed?,discarded?,dropped?}`，`items` 是整份替换的快照，`id` 是 `clientMessageId`）报告队列。ACP agent（agy、pi、自定义）一次只收一个 prompt，所以由 hub 替它排队，事件形状相同：

- ACP 会话不空闲（或 hub 队列里还有消息）时收到的 `followup` / `steer` 由 hub 按到达顺序暂存（文字、`clientMessageId`、已暂存的图片），回执 `{accepted:true}`，并发一条 `pending.changed`，`items` 列出全部等待项，`placement` 一律是 `followup`（ACP 没有插话）。上限 20 条，超出回 `{accepted:false,dropped:true}`，不暂存。会话空闲且队列为空时，`steer` 也当下一回合发出。`turn` / `now` 不进队列，行为不变（回合中会被后端拒为 `busy`）。
- 回合结束、会话空闲且没有未了结的取消时，hub 把最早的一条作为普通回合交给后端，其余继续等。它的 `user.message` 发布时同一批事件里紧挨在前面插入 `pending.changed {claimed:[id]}`（与 Claude 在输入开始时 claim 相同），App 的待发气泡据此落定。后端明确拒绝（`accepted:false,dropped:true`）报 `dropped:[id]`；调用抛错或拒绝未带 `dropped` 说明不了是否执行过，报 `discarded:[id]`。两种都不重试，接着发下一条。
- 用户停止（`cancel` 的 `cause:'user'`，App 默认）保留队列：回执的 `stillQueued` 带上仍在等的 id，取消了结、回合结束后照常发出下一条——与 Claude/Codex 对 `user` 取消的处理一致。`cause:'interrupt'` 清空尚未发出的项，报 `discarded`（与 Codex 相同）。取消未了结期间队列不动。
- `close` / `close-all` / 空闲回收 / hub 关闭直接丢弃队列，不再发事件（会话已不在，与 Codex 关闭时一致）；暂存图片随会话清理。agent 进程自己退出时，在 `closed` 之前发一条 `pending.changed {items:[],dropped:[...]}`：这些消息从未执行，客户端可保留重发。队列非空的会话不算空闲，不会被回收或在名额满时被挤掉。
- `pending.changed` 和其他事件一样进日志，所以后挂上的、重连的客户端从快照里看到的队列与 Claude/Codex 相同。主机不提供撤回或编辑排队项的操作（原生后端也没有经本通道开放的此类操作）。

`open` / `attach` / `capabilities` 的能力里 `queues: true` 表示回合中发送的输入会排队而不是被拒；本主机上所有后端都为 true。旧主机没有这个字段，客户端按 false 处理。

## 外部 Agent 会话控制：目标、子代理、MCP、改名

以下操作都只接受 live 会话的 `key`，后端会话没有对应能力时回 `unsupported`，参数不合规回 `bad-request`，都不重试。`capabilities`（以及 `open` / `attach` 快照）用布尔值标出哪些可用，客户端只在为 true 时显示对应控件；旧主机没有这些字段，按 false 处理。

| op | 参数 | result | 能力标志 |
|---|---|---|---|
| `goal` | `{key,action:'set',objective,tokenBudget?}`；`{key,action:'pause'\|'resume'\|'clear'}` | `{}`；目标变化由后端的 `goal.change` 事件报告 | `goals`（Codex） |
| `subagent-stop` | `{key,agentId}` | `{stopped:boolean}`；false 表示后端不认得这个 id | `subagents`（Claude、Codex） |
| `subagent-history` | `{key,agentId,window?:{count,skipFromStart,sourceCursor?}}` | `{events,parentAgentId,uuids,hasOlder,skippedFromStart,sourceCursor?}` | `subagentHistory` |
| `context` | `{key,detail?:'summary'\|'full'}` | `{used,max?,categories,sections?,files?,skills?,tools?}` | `context`（已有） |
| `mcp-reconnect` | `{key,server}` | `{}` | `mcpReconnect`（Claude 按名重连；Codex 重载全部服务器） |
| `mcp-toggle` | `{key,server,enabled:boolean}` | `{}` | `mcpToggle`（Claude） |
| `rename` | `{key,title}` | `{}`；新标题由 `session.title` 事件报告 | `rename` |

- `goal`：`objective` 去掉空白后不能为空，最长 64 KiB；`tokenBudget` 省略或为正整数。
- `subagent-history`：不带 `window` 取最新一页；往前翻时把上一页的 `skippedFromStart`、`sourceCursor` 原样带回，`count` 是想要的条数（正整数）。Claude 按 `count` / `skipFromStart` 从磁盘记录切片，Codex 只认 `sourceCursor`。`events` 与实时子代理事件同一口径（带 `parentCallId`），图片换成描述并登记到该会话，可用图片路由读取。整页超过通道单帧上限回 `subagent-history-too-large`。
- `context`：省略 `detail` 等于 `summary`，结果形状不变；`full` 时后端能分项的（Claude）多带 `sections:[{name,tokens}]`、`files:[{path,tokens}]`、`skills:[{name,tokens}]`、`tools:[{name,tokens,server?}]`，不能分项的照常只回摘要。
- 上下文占用会自己推来，不用查：后端不发 `context.usage` 的（Claude），主机在主线每条回复后按该回复的用量补一条 `{type:'context.usage',used}`，打开会话、每轮结束、压缩结束和换模型后再按 `summary` 补 `{used,max}`；日志只留最新一条。
- `rename`：`title` 去掉空白后不能为空，最长 1024 字符。

能力里另有 `fork`、`rewind` 两个布尔值，只表示后端有此能力；主机还没有对应操作。

## 外部 Agent 会话费用

`GET /dsh-go/v1/agent-backends` 的 `live` 列表、channel 的 `list.live`、`open` / `attach` 快照和 `events` 信封都携带 `cost`：没有收到费用报告时为 `null`，否则为公开 `CostReport` 的完整 `{amount,currency,source}`。`amount` 保留原值（含 0 和有限负值），`currency` 保留后端单位，不默认 USD；`source` 为 `backend` 或 `estimate`。客户端应整份替换报告，不把累计金额再次相加；旧主机省略该字段也表示未知。

主机只从当前 live instance 实际接纳的 history 和实时 `turn.end.cost` 取得报告，保留最近一次不同 turn 的报告；缺少 cost 的结束事件不清空已有值。相同 turn 的结束事件按公开 turn 身份只接纳一次，历史与订阅重叠不能让旧报告回退最新值，不按 turn 数字、时间戳或金额大小猜先后。费用状态独立于保留日志上限，attach、detach 和原地对话 reset 不重新记账；关闭后重建的实例从自己的实际 history 开始。此字段不承诺后端没有报告的历史、账单或跨主机重启持久化，也不从 token、context 占用或价格表估算。原始事件保持不变，token 用量仍是各事件的原始字段，未提供会话 token 合计。

## 看屏台词

`POST /dsh-go/v1/companion/screen-lines` 仅接受 Host owner，目标必须是完整伙伴预设的会话。请求为 `{sessionId,id,text,saidAtUtc,source:{provider,model}}`；`id` 沿用手机实际展示时的 `screen:<sessionId>:<uuid>`，时间为原说话时刻的 UTC 毫秒，模型来源取自生成那句台词的实际请求。

引擎按台词 id 去重，在当前轮结束、下一轮读取历史前追加普通 assistant 记录。会话格式需要完整 turn/step 信封；因此每条台词会占一个记录中的轮和步骤，但不会启动模型请求或构造用户消息。原说话时间保存在 `data.saidAtUtc`，日志自身的 `event.time` 仍是实际提交时间。压缩与历史窗口使用原有消息规则。

成功响应为 `{ok:true,status}`，状态是 `appended`、`queued`、`duplicate` 或 `dropped`。队列只在当前引擎进程内，App 单次投递，断线和旧接口失败静默结束，不重放。新 bridge 遇到未安装引擎追加接口时返回 503 `companion/screen-lines-unavailable`。App 不为此另发能力或版本探测。完整模式不再发送临时 `screen` context 事件，原 `screenEvents` 声明移除；轻量模式的本地事件行为保留。

此 HTTP 路由沿用现有 carrier 范围：本机与 SSH 可达。非 HTTP carrier 使用现有 `session/prompt` 的独立类型分支，wire args 为 `{request:{kind:"companion-screen-line",sessionId,id,text,saidAtUtc,source:{provider,model}}}`，不带普通 prompt 的 `requestId`、`mode`、`content`。旧引擎的实际 codec 因缺少这三个必需字段而在 dispatch 前拒绝；不能在合法普通 prompt 上只附加一个屏幕标记，因为旧 codec 会丢弃未知字段、继续接受用户输入。

新分支只接受真实 `ctx.invocation.peer.principal.kind === "owner"`，请求里的 provenance 不授予权限，没有 invocation 的直接内部调用也不视作 owner。HTTP 与 RPC 共用 `dshGoCompanionScreenLines` 服务、完整伙伴 preset 校验和原 Agent 队列。普通 queue/steer prompt 保持原路径。RPC 成功仅返回既有 `{accepted:true}` 作为本次请求的处理确认，不承诺台词已经落盘；旧端拒绝或断线由 App 原有台词投递支路静默结束，不退回用户 prompt 或命令，不跨重连重放。

本仓 Relay carrier 已将该 args 通过原 `harness.remote.call` 信封发送，未增加白名单端点。本地验证覆盖真实 codec、Gateway、SessionController、Agent 与 Dart tunnel；外部 Relay Host 的端到端验证为 **NOT_RUN**。它仍要求外部 Host 把该请求原样送入新版引擎，并提供实际 owner Peer；不能用本仓 fake Host 的行为证明外部插件已经支持。

## 错误形状

桥业务错误使用 `{error:{code,message}}`。已有 `v` 保留；plugin-config 的安全字段路径是 `error.path`。原稳定错误码、HTTP 状态以及 session、companion 的命名空间不改。桥总兜底的未知路由是 404 `route-not-found`；路由内资源缺失继续用原来的 `not-found`、`entry-unavailable` 等码。

客户端先读嵌套 `error`，再兼容旧平铺 `{code,message}`。文本或 HTML 仍映射到 `dsh-go/http-<status>`，不直接把 HTML 当作显示消息。

通用认证拒绝保留原传输形状。桥自身 HTTP 和 stream upgrade 只接受 Host owner；新宿主沿用 WebServer 传入的已认证 Peer，伙伴嵌套路由复用同一身份并继续检查撤销和连接关闭，不重复进入另一个插件的认证服务。使用公开 `connection.admit()` 且已移除旧 `requestRejection()` 的宿主由 WebServer 执行路由认证，inventory 的 `routeGuardMode` 为 `native`；旧宿主继续使用补丁或桥的路由守卫。`routeGuard` 仍由无凭据探针测量。上游 webserver 可在桥之前拒绝，`zzzz-plugin-config-readability.diff` 仍可回答旧平铺的 `host-unavailable` 503；桥自身的 unavailable 响应为嵌套形式。不能把“业务错误统一”解读为反向代理或上游守卫的每个响应都必定具有 `error`。

## 客户端入口与 404

`DshGoApi.readDshGoBridgeCapabilities()` 返回 `DshGoBridgeCapabilities?`。只有无机器码或 `route-not-found` 的 404 返回 null（旧桥/未协商）。非 404、其他机器码、错误 JSON/字段、未知协议主版本都抛出，不缓存成“不支持”。未知整数主版本产生 `dsh-go/unsupported-version`；缺少或不合法的 `v` 是协议错误。未知能力名允许保留，调用方只识别自己使用的名字。

`readDshGoContributions` 的成功 200 校验显式 `v:1`；`previous` 应来自同一桥、同一组 caps 的先前成功读取，304 直接返回该对象，不重复检查已经解析过的主版本。成功不先发能力查询，桥实现版本较高或较低也不改变 v1 的解析。

| contributions 结果 | 行为 |
|---|---|
| 200，`v:1` | 正常返回，无额外协商 |
| 304，已有先前成功读取的 previous | 返回同一 previous 对象，无额外协商 |
| 404，嵌套或平铺的资源码 | 原码抛出，无额外协商 |
| 404，`route-not-found` | 返回 null，无额外协商 |
| 404，无码；能力响应 v1 包含 native-ui | 抛原 HTTP 404，不隐藏实现不一致 |
| 404，无码；能力响应 v1 不含 native-ui | 返回 null，明确未宣告 |
| 404，无码；协商端点也无路由 | 返回 null，保持旧桥降级，含义仍是未协商 |
| 协商中 401/403/5xx、其他结构化404、网络异常、未知主版本 | 实际错误向上传播 |

`ClientInventoryApi.readBridgeInventory()` 对 404 使用同样的顺序，检查的能力名为 `inventory`：先读嵌套错误，再兼容平铺错误；资源码抛为 `client-inventory/<code>`，保留消息、path 和 status；`route-not-found` 直接返回 null；只有无码404才调用上述协商入口。协商明确有 inventory 时抛 `client-inventory/http-404`，无此能力或旧桥未协商时才返回 null。协商自身的错误保持 `dsh-go/...` 或协议/传输异常，不改写成 inventory 不支持。

inventory 成功仍只发一个请求，成功模型保持原有读取方式；其非404 HTTP错误仍是 `client-inventory/http-<status>`。`readClientInventory()` 是尽力聚合接口，boot 与 bridge 这两个可选部分失败时仍降低 tier；它没有把失败保存成“桥不支持”。需要区分资源错误的调用方使用 `readBridgeInventory()`。

占位表的 `bootRev` 是上报页面的 graph，`currentRev` 是桥读取 inventory 时的 graph。合法的插件变更或仍打开的旧页面可以使两者不同；桥保留旧表，同时返回 `occupancy.stale: true`。Dart 的 `BridgeInventory.occupancyStale` 保留该信号；聚合时即使独立的 `GET /` 失败、尚未完成或取得的仍是旧 graph，也不能把它改判为新鲜表。`stale: false` 不覆盖客户端已有的缺表、缺 `bootRev` 或与页面版本不同的判断；旧桥缺省该字段时沿用这些旧判据。该标记只描述这次桥响应的快照，不保证两次 HTTP 读取原子一致，也不增加协商或重试请求。

每次需要探测时重新读取，没有进程级缓存或第二套连接状态机。`timeout` 是每个 HTTP 请求的超时，不是整个方法的共享预算；无码404时最多再做一次能力请求，网络等待最坏接近两倍 `timeout`（默认约16秒）。成功、资源错误与明确路由缺失不增加请求。显式 `route-not-found` 是当前请求的直接路由缺失证据，当前 API 不接收调用方缓存的协商对象。持有其他代次声明的调用方不应据旧声明覆盖当前结果。

## 新旧双向兼容

| 组合 | 行为 |
|---|---|
| 支持嵌套和平铺错误的旧客户端 + 新桥 | 成功体与既有路由保持兼容；新增协商端点不影响旧调用 |
| 新客户端 + 未实现协商端点的 v1 桥 | contributions 的 v1 成功照常；协商端点旧404返回 null；旧平铺错误仍可读取 |
| 新 App + 新桥 | v决定可解析性，列表决定实现是否宣告；资源404不再泛化成旧桥 |
| 新 App + 无桥 Host | 业务端点与协商端点均旧式404时仍可降级；认证/服务器错误不会误报无桥 |
| 新 App + 未支持的主版本 | 抛 `dsh-go/unsupported-version`，不套用v1默认值 |
| 非 HTTP carrier | 原生 API 沿用 `dsh-go/unsupported`，inventory 沿用 `client-inventory/unsupported`；不创建旁路连接 |

contributions 的 HTTP 成功体必须显式携带 `v`；缺少或不合法的值是协议错误。`DshGoContributions.fromJson` 是宽松模型读取器，缺省值不改变 HTTP 合同。plugin-config 客户端先读嵌套 `error`，再兼容平铺字段；服务端无需重复输出平铺别名。

## 缓存与契约验证

协商入口不缓存结果。调用方若缓存协商对象，必须按当前 Host/mux generation 管理失效；不得永久缓存 null，也不得把旧代次的声明用于新连接。

`bridge-http-errors.test.mjs` 使用 loopback HTTP 与模拟 Cordis/Connection，验证能力列表、GET/HEAD 元数据一致、HEAD 无正文、动态权限接口独立以及401/403/503入口。`route-guard.mjs`、`native-bridge.mjs` 覆盖实际 Host 路由契约。Dart fake Host 覆盖旧桥、空能力列表、未知能力、资源404、协商失败、主版本检查和成功读取的请求次数。

## 外部 Agent 清单与指令文件

三个 owner 通道操作都使用 live 会话的 `key`：

| op | 参数 | result |
|---|---|---|
| `inventory` | `{key}` | `{mcpServers,skills,subagents,instructionFiles}` |
| `instruction-file` | `{key,path}` | `{path,text}` |
| `instruction-file-save` | `{key,path,text}` | `{path}` |

`mcpServers` 为 `[{name,status,toolCount?,scope}]`，status 为 `connected|failed|pending|needs-auth|disabled`，scope 为 `project|user|local|null`；`skills` 为 `[{name,description,scope}]`；`subagents` 为 `[{name,description}]`；`instructionFiles` 为 `[{path,scope:'project'|'user',exists}]`。主机原样转发 dsh-TUI 给出的清单，不从事件或文件名猜测内容。

Hub 调用 bundled dsh-TUI 导出的 `inventory(session)`，只接受当前 live 会话，已关闭的 key 返回 `not-live`。Claude 列实时 MCP 状态、当前 query 的技能/子代理名称和 `CLAUDE.md`（项目、存在时的 `.claude/CLAUDE.md`、配置目录）；Codex 列该 thread 的 MCP、技能和 `AGENTS.md`（会话目录、Codex home），子代理为空；ACP（含 agy）只列启动时传入的 MCP（`pending`、无工具数），其余为空。

最近一次清单按主机**成功完成并发布**的顺序确定，每次完整替换该 live 实例的路径名单。失败保留上次成功名单，成功的空名单撤销全部路径；并行调用按完成顺序更新。关闭后同 key 重开是新实例，旧查询的晚结果以 `not-live` 失败。同一 live 的重连、detach、resume 去重保留名单。

读写只接受名单里逐字列出的 path，未取得清单或未列出的路径报 `bad-request`，不自动查询清单；同一文件的其他写法不会互相授权。`exists` 是清单的观察值，不决定是否允许新建。

文件按 UTF-8 读写，空正文与空白原样保留。缺文件读取作为 I/O 失败返回，不能冒充空文档。save 在已有父目录创建本次临时文件，写完后 rename；父目录不存在则失败，不建目录。许可检查与文件操作在同一同步执行段，关闭或清单更新不能插入检查与提交之间。I/O 失败沿既有 command 回执返回 `failed`，不改变名单。正文沿通道消息预算校验，超过通道大小的文件不因此获得额外传输能力。

## 外部 Agent 交接包

owner 在 `/dsh-go/v1/agent-backends/channel` 发送 `{id,op:"handoff",key}`，成功仍使用 `{id,ok:true,result}`。这是只读操作：从该 live session **当前保留**的事件日志提取结构化事实，不读取主机文件、私人记忆或其他会话，不调用模型，不自动新建目标会话，不自动 submit。调用方应展示包、让用户确认后，自行将确认内容作为目标后端新会话的首条输入。sessionId 不跨后端恢复。

结果固定为 `v:1`、`scope:"retained-session-log"`，`source` 含 `key,backendId,sessionId,eventCount`，以及下表中的数组字段；缺失信息保持空数组。日志可能已经压缩或裁剪，scope 不承诺完整历史。每条事实的 `source` 含保留日志从 0 开始的 `eventIndex`、事件 `type`、存在时的 `seq`；数组内条目再带 `itemIndex`。该索引仅定位本次保留快照，不是永久历史编号。

| 字段 | 提取依据与界限 |
|---|---|
| `goals` | 最新有效 `goal.change.goal` 的 `id,objective,phase,blockedReason?`。`clear` 清除，`round` 不替换目标。不会把用户普通文字猜成目标。 |
| `completed` / `todo` | 最新 `todo.write` 完整快照，保留 `kind:"todo-status",text,status`；completed 状态进前者，其余进后者。这是后端报告的计划状态，不是验证通过。 |
| `decisions` / `constraints` / `userLimits` | 当前中立合同没有一般语义的对应字段，均为空。权限结果、自然语言和工具名不会自动变成目标后端的决策或授权。 |
| `files` | 非 error 的结果 presentation：read.path、files 的明确交付、search 的结果路径、diff 的路径与移动目标。保留类型和出处，路径按报告值复制，不检查文件当前存在或内容。 |
| `changes` | 非 error 的 `tool.result.presentation.card:"diff"`。只复制合同内的 diff 字段；`oldText:null` 保持未知，不解释成空文件。调用阶段的拟议 diff、失败结果都不构成已报告改动。 |
| `verifications` | `kind:"terminal-result"`，保留真实 `exitCode,signal,isError,output`，未知值为 null。只报告进程结算；exitCode 0 不自动等于测试通过。标题与 cwd 可来自精确匹配的前置 terminal call，并以 `callSource` 指出来源。 |
| `userMessages` | 仅 `user.message.source:"user"` 的 text 原文及出处，作为待确认的用户陈述。不会把“测试通过”等用户文字变为验证事实。 |

tool call/result 只按同一 parentCallId、turn、step 和 callId 关联；若调用已不在保留日志内，不补猜标题或 cwd。`session.reset` 清除当前 goal/todo 状态和待关联调用；此前已记录的用户陈述、文件与结算结果仍以各自出处保留，不能据此推断重置后的文件现状。每个数组按原日志与条目顺序输出，不添加当前时间或随机数，不作生成式归纳；同一来源标识和同一日志序列产生相同输出。

injected、system.prompt、compaction 文本、任意 custom/native 数据和未结算流片段不进入包。即使包中包含命令输出或用户原话，它们也只是待确认的源材料；包本身不授予目标后端执行权限。

成功回执按现有通道 **4 MiB UTF-8** 消息上限检查，包括 id 与信封；超限返回 `handoff-too-large`，不暗中截断、不换协议、不发送到其他后端。key 不属于 live session 返回既有 `not-live`。本协议只交付结构化包，不声称客户端的确认界面已实现。

## 自定义 ACP 后端

owner 在 Agent channel 使用以下操作，回执仍为 `{id,ok,result|error}`：

| op | 输入 | result |
|---|---|---|
| `custom-agents` | 无 | `{agents:[{id,label,command,args}]}` |
| `custom-agent-add` | `agent:{label,command,args:string[]}` | `{id,label,command,args}` |
| `custom-agent-remove` | `backend:<自定义后端id>` | `{}` |

id 由主机分配为 `acp:custom-<uuid>`，重启后不变，不能用此接口改写预设。label、command 不可为空，字符串不得含 NUL；参数数组原样交给 ACP 工厂，桥不拼 shell 命令。只存这三个字段，env、凭据、MCP 设置不经此接口。

注册仅保存配置；`custom-agents` 仅读配置。常规后端列表会像预设一样探测命令，并给自定义行带 `custom:true`。检测和新建会话仍执行主机上的外部程序；没有自动提交、协议切换或输入重试。App 编辑界面由调用方实现。

配置保存在 Agent 数据目录的 `custom-acp.json`，中枢串行读写，写临时文件后替换；文件损坏报 `custom-agents-invalid`，不会被空列表覆盖。外部手工编辑在重启后生效。

删除只撤销注册，已运行会话仍可按原 key attach，或以原 sessionId resume 到同一个活进程；不会关闭进程、删除历史或重发输入。之后新建该后端进程报 `unknown-backend`；要结束原会话仍显式使用 `close`。删除不存在或预设 id 报 `unknown-custom-agent`。
