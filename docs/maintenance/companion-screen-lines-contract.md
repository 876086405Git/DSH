# 看屏台词进入主机会话的回合边界

## 问题与范围

完整模式的看屏台词已经由手机或 auxiliary 模型生成并说出。它需要成为绑定 Session 的普通 assistant 历史，后续用户输入、聊天页、小屋与 compaction 才能读取同一句话。单独追加裸 `assistant/message` 虽可在内存中投影，却不满足发布版 JSONL 解码器的 open turn/step 要求；等待 `whenIdle()` 又会越过同一 driver 内连续处理的下一轮真实用户输入。

`companion-screen-lines.diff` 在现有 ReactLoopAgent 上添加 `dshGoAppendScreenLine(line)`。bridge 的单一 `dshGoCompanionScreenLines` 服务负责输入、会话归属和完整模式 preset 校验；HTTP 与类型化 RPC 共用它。引擎负责自己的 live Session、回合所有权和持久化边界。旧引擎没有该方法时，桥返回原有兼容错误，App 这条 best-effort 支路不重试、不影响已经显示的台词。没有额外版本握手、重放队列或新模型请求。

此接口只记已经说出的台词，不把它当作用户输入，也不执行工具。轻量模式的本地近期事件不走该接口。HTTP/SSH carrier 使用 HTTP 路由；Relay 等非 HTTP carrier 使用下面的独立请求分支。

## Relay 的类型化入口

`companion-screen-lines-rpc.diff` 扩展锁定引擎的 `SessionPromptRequest` 判别联合，并同步 Host codec、remote-client codec、类型声明和普通命令内部的窄类型。现有普通请求可继续省略 kind；新请求必须是 `kind: "companion-screen-line"`，只带台词的 `sessionId/id/text/saidAtUtc/source`。新分支的字段不会被丢弃成普通 prompt；旧 schema 则因缺少 `requestId/mode/content` 拒绝它。

实际 Gateway 先校验 codec，再建立含真实 Peer 的 invocation；新分支额外要求该 Peer 是 owner。不能以 `principalOf(...) === undefined` 代替此检查，因为该 helper 对 owner 和无 invocation 的内部调用都返回 undefined。请求正文不能设置 Peer。普通 queue/steer 的用户身份、时区和内容沿用原分支；新分支不进入 `commands.prompt`。

请求随后调用 bridge 共用服务；目标必须仍是完整伙伴预设。resolveAgent 的 await 返回后，若调用 signal 或 Peer 已结束便丢弃。已接受的台词由同一个 Agent 队列决定写入边界，没有额外 Relay 队列或模型调用。RPC 回执 `{accepted:true}` 仅表示本次调用已处理，队列写入和失效丢弃仍遵守下表。

本仓 carrier 对已有 `session/prompt` 端点原样转发 args，无新增 allowlist 项。外部 Host 若对 payload 或 Peer 有额外限制，仍可拒绝；旧端失败由现有 `rememberScreenLine` 的 best-effort callback 消化，不伪造用户文本，也不调用用户命令。外部 Relay 端到端验证为 **NOT_RUN**。

## 引擎接口

输入为桥已验证的 `{id, text, saidAtUtc, source: {provider, model}}`，可附带桥使用的 `sessionId`。写入目标始终是本 Agent 的 `session`；source 是生成台词时捕获的真实模型身份，不读取追加时主会话的新选择。`saidAtUtc` 为 UTC 毫秒，原 event.time 继续表示追加时间。

返回 `Promise<{ok: true, status}>`：

| status | 含义 |
| --- | --- |
| `appended` | idle 调用在已有 `runMaintenance` 所有权下同步追加，显式 flush 返回 true |
| `queued` | Agent 正在工作，台词进入这个 Agent 的进程内 Map，等待最近可写边界；不是落盘回执 |
| `duplicate` | 同一 id 已在 pending Map 或 Session 的 assistant 日志中 |
| `dropped` | 所有权、preset、生命周期或写入条件已失效，或追加/flush 失败；不重试 |

`dropped` 不承诺内存日志完全没有变化：flush 失败可能发生在内存追加成功之后。调用方不因该状态发起重放。pending 不是持久化工作项，进程退出会丢失尚未写入的台词。

首次调用才从 `snapshotEvents()` 扫描 `screen:` assistant id 建立 seen Set；之后 pending 与 seen 按同一 id 去重。重新打开 Agent 后再次从持久日志恢复去重依据。队列归当前 Agent 所有，不跨 Agent 生命周期继承。

## 同步排空与记录结构

`dshGoDrainScreenLines()` 必须同步完成日志追加，随后启动并捕获 `sessions.flush()` 的 Promise。driver 的边界钩子不 await 这个 Promise，因此不会在排空与下一个 inbox claim 之间制造可插入异步工作的间隙。idle 入口则通过已有 `runMaintenance` 等待自身的 flush 回执。

每次排空只接受注册表仍指向当前 Agent/Session、两者 scope 仍活跃、preset 仍为 `dsh-go-companion-full` 的台词。`cancel({kind: 'disposed'})` 清空 Map 并将同一字段置 null，永久结束该 Agent 的接受资格；`dshGoDeleting` 同样丢弃。普通用户取消不撤回已经说过的台词。

可写边界来自既有 `turnBoundaryOf(session).openTurnStartSeq === null`，不增加另一个 phase 状态标记。还要求 `inbox.claimed` 为空：已有 inbox 投影在 completed turn/end 清除 inFlight，真实输入恢复失败时不能用屏幕回合替它结算。无法满足任一条件就丢弃屏幕 pending，保留真实输入的恢复链。

队列按 `saidAtUtc` 排序，每句形成一个独立、递增的完整信封：

1. `turn/start`，同时推进 running phase.turn 或 maintenance / companion-task phase.lastTurn。
2. `step/start`，step 为 1。
3. 如果 surface 为空，以标准 `createSystemMessage('')` 写入空 system head；现有 SystemPromptProjection 在第一次实际请求时替换它。
4. `assistant/message`，保留稳定 `screen:` id、`stream: []`、真实 model source、`saidAtUtc`，并使用 `surfaceOp: 'append'`。
5. `step/end` 与 `turn/end`。正常结束为 completed；写入失败使用现有 error 结束结构，已成功打开的边界按 try/finally 尝试闭合，异常仅结束屏幕支路。

这些是正式日志回合，因此 turn outline 会出现空 prompt 的 assistant 回应，sessionStats 的 turn/step 数也会增加；它们不产生额外模型调用或虚构 token/usage 回执。已有 compaction 和 JSONL 恢复使用同一条普通历史。

排空钩子位于普通 turn/start 前、普通 turn/end 成功后、kick finally 转 idle 前、runMaintenance finally 转 idle 前，以及固定 Companion task 的 turn/start 前和外层 finally 转 idle 前。固定任务的外层钩子覆盖它在内部 turn/end 后仍 await flush 的窗口；kick 的最终钩子覆盖普通 turn/end 到 idle 的微任务窗口。

## 补丁与双平台登记

补丁位于公共链末端、OHOS overlays 之前，`targetSets.android` 与 `targetSets.ohos` 都显式登记。DSH `0.2.2-rc.1` 的 Agent 文件公共输入哈希为 `3f24d26d55bfd18bb091b6b1c5bd7a702261d06f25d6ce67d3d5ea67b2df753d`，新公共输出为 `fd2b3b3da70e731cd074a21b24f723c00a4b769a7e4691c988eee8cf47ad31f2`。

后续 `zzzzzzzzzzzzz-ohos-lifecycle.diff` 在同一文件上的 pin 随真实字节重录；新输出为 `4db7fc5b6d6bb5d4b63d7e3694f3b2cbe64fd904b4d8bd3df8856da224f816e5`。其他文件、版本与覆片内容不改。公共改动同时影响 Android 与 OHOS；这不是 OHOS 专属分支。

## 验证

主要回归入口：

```bash
DSH_PREFIX=<完整的已打补丁 npm 前缀> node --test runtime/tests/companion-screen-lines.test.mjs runtime/tests/companion-prompt-context.test.mjs
python3 -I runtime/lib/rtbuild.py patch-dsh --prefix <android-prefix> --dsh-version 0.2.2-rc.1 --target android
python3 -I runtime/lib/rtbuild.py patch-dsh --prefix <ohos-prefix> --dsh-version 0.2.2-rc.1 --target ohos
```

用例应通过真实 Session、AgentLoop 与发布版 JSONL 检查首次空 head、原 id/时间/source、连续两轮时第二个真实请求包含台词、维护期间 followup、冷读与新 Agent 去重、disposed 丢 pending、输入准备和恢复失败后仍能冷恢复真实 claim。独立实证还覆盖普通回合最终微任务窗口、固定 task 的最终 flush 窗口，以及实际 BasicCompactionEngine 读取这些普通消息。

RPC 用例还运行真实 Host/remote-client codecs、Gateway、SessionController 与 Peer，覆盖 owner/非 owner/缺 invocation、完整 preset、普通 queue/steer 来源不变、同一 Agent 幂等/排队和 resolve 期间 Peer 结束。普通 command admission 是显式 spy，屏幕写入仍由真实 Agent/JSONL 完成。`packages/dsh_remote/test/remote_client_test.dart` 的 screen 用例验证实际 Dart tunnel carrier 发出的精确信封与旧 codec 错误不 fallback；该测试中的远端是 fake Host，不是外部插件实测。

桌面 Node 的验证不能代替 Android / OHOS 真机运行，也不代表 ArkTS、OHOS 全量门禁或 Flutter 测试已经运行。
