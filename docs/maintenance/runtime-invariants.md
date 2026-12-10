# 引擎与运行时跨层不变量

汇总跨越 App、Bridge、引擎补丁或容器层的持久运行时不变量；改动对应模块前需同时检查两端契约。

## 1. 伙伴看屏台词进入主机会话的回合边界

对应补丁：`companion-screen-lines.diff`、`companion-screen-lines-rpc.diff`；共用桥服务：`dshGoCompanionScreenLines`（HTTP 与 Relay RPC 共用）。

- **定位与协议入口**：
  - 仅用于完整模式将已说出的看屏台词记入绑定 Session 的正式 assistant 历史，不作为用户输入、不执行工具、不触发新模型请求；轻量模式不走此链。
  - HTTP/SSH 走桥 HTTP 路由；Relay 走 `SessionPromptRequest` 判别联合的新分支 `kind: "companion-screen-line"`（仅带 `sessionId/id/text/saidAtUtc/source`），Gateway 强制校验实际 `Peer` 为 owner（不得用 `principalOf(...) === undefined` 替代）。
- **App 发送顺序与去重**：
  - 同一 visit 代次 / 主机 / client / 绑定 Session 内串行追加到前一条发送 Future 之后；每句先落手机本地记录，异常被消化且不重试，切换主机/角色/绑定后未发送的旧句直接丢弃。
  - 首次完整绑定前，仅快照紧邻首条真实用户输入前最多 30 分钟内、至多 8 句连续未绑定 `screen::UUID`；必须先由真实请求的 `beforeDeliver` 完成 `preparePhone`，再逐句追加台词，最后放行用户消息（先追加会导致 `memory-context-stale` 409）。
  - 「重新开始」与新建 Session 在发布前尝试 `POST /dsh-go/v1/companion/phone-memory/bind`（`sessionId/archiveId/controlRevision/historyAfterSeq`），并在绑定中保存手机来源截止序号，避免旧房未绑定 `screen::` 串入新房；重开先创建并保存新绑定，再归档旧 Session。
- **引擎写入边界与返回态**：
  - `dshGoAppendScreenLine(line)` 返回 `{ok: true, status}`：`appended`（idle 经 `runMaintenance` 同步落盘）、`queued`（运行中入进程内 Map，非落盘回执）、`duplicate`（按 `screen:` id 去重）、`dropped`（preset/所有权/生命周期/写入条件失效或失败，不重试）。
  - `dshGoDrainScreenLines()` 必须同步完成日志追加并启动 `sessions.flush()`（driver 边界钩子不 await flush，避免排空与下次 inbox claim 之间插队）；仅在 `turnBoundaryOf(session).openTurnStartSeq === null` 且 `inbox.claimed` 为空、preset 仍为 `dsh-go-companion-full` 时可写。
  - 每句按 `saidAtUtc` 升序写成完整 JSONL 信封：`turn/start` → `step/start(1)` →（空 surface 时补 `createSystemMessage('')`）→ `assistant/message(surfaceOp: 'append')` → `step/end` → `turn/end`。
- **验证**：`DSH_PREFIX=<prefix> node --test runtime/tests/companion-screen-lines.test.mjs runtime/tests/companion-prompt-context.test.mjs`、`packages/dsh_remote/test/remote_client_test.dart`、`app/test/companion/companion_agent_visit_test.dart`。

## 2. 定时任务确认边界（助手工具 vs 界面 Remote）

- **规则**（与官方 DSH `0.2.2-rc.1` 一致）：
  - **有 `actor`（助手工具 `schedule_create` / 修改）**：必须先经用户确认完整任务再进入串行提交（等待确认期间不持有写队列）；拒绝、取消、超时、服务停止或无确认界面均不保存；批准仅覆盖本次变更；子代理在 `runForCaller` 拒绝。
  - **无 `actor`（用户界面经 Remote `schedule.create` / `edit` / `run`）**：不弹确认，直接提交；与助手路径共用删除准入、目标、未来时间与 `expectedUpdatedAt` 冲突校验。
- **原因**：网页凭据明文位于 `~/.dsh/.credentials.yaml`，能直接调 Remote 的本机进程同样能经 `$events/result` 应答确认，对无 actor 路径加确认既挡不住凭据持有者，还会破坏官方页面直连保存。
- **验证**：`DSH_PREFIX=<prefix> node --test runtime/tests/schedule-authorization.test.mjs`、`runtime/tests/schedule-remote-origin-live.mjs`、`runtime/tests/schedule-tool-web-live.mjs`。

## 3. tawcroot 手机存储绑定边界（`runtime/tawcroot/bind-aware-oracle.diff`）

- **触发条件**：已授权手机存储绑定至 `/sdcard`，`/root/手机存储` 为指向它的符号链接，而 rootfs 内同名 `/sdcard` 残留不可搜索占位目录（如 PRoot 异常退出遗留的 mode `000` glue 目录）时，原 `prod_readlink` 预解链会返回 `EACCES`。
- **不变量**：`prod_readlink` 遇到已激活的绑定目标或其子路径时停止查询 rootfs shadow，沿既有 ENOENT 停步分支保留 suffix，交由最终绑定路由选 fd 并执行只读检查；不新增绑定、不改变 `NOFOLLOW/lstat/readlink` 与权限语义。
- **构建与验证**：更新上游 tawc pin 时须复核所有旧块唯一性，manifest `sourcePatches` 按序记录本地 diff 路径与 SHA256。
  - `python3 -m unittest discover -s runtime/tests -p test_tawcroot_build.py`
  - `python3 runtime/tawcroot/build.py --archive <pinned-tawc.zip> --offline --ndk <ndk-path>`
