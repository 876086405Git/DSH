# 看屏台词进入主机会话的回合边界

## 问题与范围

完整模式的看屏台词已经由手机或 auxiliary 模型生成并说出。它需要成为绑定 Session 的普通 assistant 历史，后续用户输入、聊天页、小屋与 compaction 才能读取同一句话。单独追加裸 `assistant/message` 虽可在内存中投影，却不满足发布版 JSONL 解码器的 open turn/step 要求；等待 `whenIdle()` 又会越过同一 driver 内连续处理的下一轮真实用户输入。

`companion-screen-lines.diff` 在现有 ReactLoopAgent 上添加 `dshGoAppendScreenLine(line)`。bridge 的单一 `dshGoCompanionScreenLines` 服务负责输入、会话归属和完整模式 preset 校验；HTTP 与类型化 RPC 共用它。引擎负责自己的 live Session、回合所有权和持久化边界。旧引擎没有该方法时，桥返回原有兼容错误，App 这条 best-effort 支路不重试、不影响已经显示的台词。没有额外版本握手、重放队列或新模型请求。

此接口只记已经说出的台词，不把它当作用户输入，也不执行工具。轻量模式的本地近期事件不走该接口。HTTP/SSH carrier 使用 HTTP 路由；Relay 等非 HTTP carrier 使用下面的独立请求分支。

## App 的发送顺序

同一个 visit 代次、主机、client 与绑定 Session 内，`rememberScreenLine` 将本次发送接在上次发送的 Future 之后。每句先完成手机记录，展示与普通用户回合不等待这条发送链。上次请求返回或失败后，才开始下一句的唯一一次发送；异常被消化，后续句仍可继续，不重试已经失败的句子。

发送前重检捕获的 visit、完整模式、主机、client 与会话绑定。主机、连接、角色或模式发生现有的代次变更，或原绑定被移除、换成其他 Session 时，尚未发送的旧台词退出。不同 scope 的新句立即建立自己的发送链；旧请求完成不会改写新链。已经发出的请求仍固定指向原 Session，普通用户取消不撤回已说出的台词。

这修复了同一绑定内两个成功请求因为网络上行快慢而分次落入主机日志的倒序。引擎下面的时间排序只覆盖同次排空，不能重排早已写入的历史。HTTP `appended` 会等待 flush；`queued` 只表示进入同一个 Agent 的队列。超时等未知结果或不同 scope 间不承诺全局排序：尤其 RPC 超时后，已发送的旧请求可能仍由主机处理，App 不重放、不插入旧历史。

发送链仅在本进程内保留待发 Future，不设新的在线丢句容量、过期时间或持久补发。连续快速说话而主机回执长期较慢时，待发量会增长。原有 HTTP 请求期限是 8 秒；Relay 的会话建立发生在其 RPC 期限开始之前，不能将整个 Relay 调用视为 8 秒上界。切换 scope 不等待旧链。首次绑定之前 `screen::` 台词的处理是独立的绑定规则，不由这里的普通发送链推断。

## Relay 的类型化入口

`companion-screen-lines-rpc.diff` 扩展锁定引擎的 `SessionPromptRequest` 判别联合，并同步 Host codec、remote-client codec、类型声明和普通命令内部的窄类型。现有普通请求可继续省略 kind；新请求必须是 `kind: "companion-screen-line"`，只带台词的 `sessionId/id/text/saidAtUtc/source`。新分支的字段不会被丢弃成普通 prompt；旧 schema 则因缺少 `requestId/mode/content` 拒绝它。

实际 Gateway 先校验 codec，再建立含真实 Peer 的 invocation；新分支额外要求该 Peer 是 owner。不能以 `principalOf(...) === undefined` 代替此检查，因为该 helper 对 owner 和无 invocation 的内部调用都返回 undefined。请求正文不能设置 Peer。普通 queue/steer 的用户身份、时区和内容沿用原分支；新分支不进入 `commands.prompt`。

请求随后调用 bridge 共用服务；目标必须仍是完整伙伴预设。resolveAgent 的 await 返回后，若调用 signal 或 Peer 已结束便丢弃。已接受的台词由同一个 Agent 队列决定写入边界，没有额外 Relay 队列或模型调用。RPC 回执 `{accepted:true}` 仅表示本次调用已处理，队列写入和失效丢弃仍遵守下表。

本仓 carrier 对已有 `session/prompt` 端点原样转发 args，无新增 allowlist 项。外部 Host 若对 payload 或 Peer 有额外限制，仍可拒绝；旧端失败由现有 `rememberScreenLine` 的 best-effort callback 消化，不伪造用户文本，也不调用用户命令。外部 Relay 端到端验证为 **NOT_RUN**。

## 引擎接口

输入为桥已验证的 `{id, text, saidAtUtc, source: {provider, model}}`，可附带桥使用的 `sessionId`。写入目标始终是本 Agent 的 `session`；普通台词的 source 是生成时捕获的真实模型身份，不读取追加时主会话的新选择。首次绑定导入的旧手机台词没有保存模型来源，沿用 auxiliary 手机文本的 `provider: 'unknown', model: 'unknown'` 缺失标记。`saidAtUtc` 为 UTC 毫秒，原 event.time 继续表示追加时间。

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
4. `assistant/message`，保留稳定 `screen:` id、`stream: []`、原 model source（或旧手机文本的 unknown 标记）、`saidAtUtc`，并使用 `surfaceOp: 'append'`。
5. `step/end` 与 `turn/end`。正常结束为 completed；写入失败使用现有 error 结束结构，已成功打开的边界按 try/finally 尝试闭合，异常仅结束屏幕支路。

这些是正式日志回合，因此 turn outline 会出现空 prompt 的 assistant 回应，sessionStats 的 turn/step 数也会增加；它们不产生额外模型调用或虚构 token/usage 回执。已有 compaction 和 JSONL 恢复使用同一条普通历史。

排空钩子位于普通 turn/start 前、普通 turn/end 成功后、kick finally 转 idle 前、runMaintenance finally 转 idle 前，以及固定 Companion task 的 turn/start 前和外层 finally 转 idle 前。固定任务的外层钩子覆盖它在内部 turn/end 后仍 await flush 的窗口；kick 的最终钩子覆盖普通 turn/end 到 idle 的微任务窗口。

## 首次绑定与手机旧记录

首次完整模式绑定前，App 以这一条真实用户来源的手机会话、角色、序号和说话时间取快照，只选它前面连续的 `screen::UUID` assistant 段；普通用户/assistant 或已绑定台词都会结束这个段。取原说话时间不晚于用户、相距至多 30 分钟的最近 8 句，按原时间和序号排列。已有绑定、重试及删除后替换主机会话不导入；此前一次真实输入已形成边界，后续输入不会补发那次旧段。

绑定完成后，先由第一条真实请求自己的 `beforeDeliver` 准备手机记忆；空卡片选择同样需要在干净 Session 上绑定。准备成功后，这一批台词保留原 id 和时间逐句追加，再放行同一个 requestId 的用户消息。若先追加屏幕回合，真实 `preparePhone` 会以 `memory-context-stale` 拒绝，导致用户请求被移到没有这些台词的新会话。旧 Host 不提供 prompt-context 时仍走原来的兼容路径，不另设能力门槛。

桥接受属于目标 Session 的 `screen:<Session>:UUID` 或尚未绑定的 `screen::UUID`，仍沿用同一权限、preset、幂等与 Agent 回合边界。批次挂在当前绑定的发送尾部，每次发送前检查原运行和绑定；取消或换绑定停止剩余批次，追加抛错则静默结束批次，不重试。只等待这一份首次绑定快照，不让普通用户回合等待一般看屏发送链。

完整模式小屋记录从主机读消息，并以手机旧行补齐主机已取回事件里没有的台词。主机侧去重键来自 `AssistantMessageEvent.message.id`，不是 `AssistantChatItem` 的 `a<seq>` 展示键；相同文本、不同台词 id 仍是不同记录。手机已绑定行按原主机会话精确筛选（以 id 最后一个冒号分开会话与唯一值），未绑定行只取当前手机会话。SQLite 仅查询这些需要显示的看屏行，不读取整个档案再在 Dart 过滤，也不套用模型历史的截止点。

尚未取回的旧页等待其周围历史，再按原说话时间展示；若仍有旧页但已加载内容没有任何 user/assistant 时间，先不补显手机行。全部历史已取回时，即使 Host 为空也照常显示。这些补齐只影响显示，不把旧手机行批量补写到任意新主机会话。

「重新开始」保留手机档案和台词的规范 id，同时在新房间绑定中保存当前档案的手机来源截止序号。新房间的未绑定补显只读该界限之后的 `screen::` 行；首次绑定默认没有界限，明确带主机会话 id 的台词继续按自己的 Session 匹配。截止点随绑定持久保存、更新模型时保留，更换手机档案时不继承旧档案的序号。

已有完整模式房间的 `startNewForCharacter` 在新 Session 仍干净时，先通过 owner-only 的 `POST /dsh-go/v1/companion/phone-memory/bind` 建立手机记忆归属，再发布正常完成的新绑定。请求只有 `sessionId/archiveId/controlRevision/historyAfterSeq` 四字段，后者来自实际 Owner 档案，不能用显示截止点替代。桥复用 `preparePhone` 的归属、代次与干净会话约束；该调用不创建用户请求、profile、lease、receipt 或 usage。随后新说出的 bound 台词可先进入这间房；第一条真实用户消息仍以自己的 requestId 正常 prepare，保持同一个 Session。

绑定请求失败不让「重新开始」失败：新 ID、模型与截止点照常发布保存，问候照常，第一条真实用户消息仍按原 prepare 准备手机记忆；保存负回执仍沿原保存错误出口。旧 HTTP 路由 404、引擎明确不支持 phone memory、Relay，以及绑定失败的这一次，都回到原行为；这些情形下“新房间先说台词、后准备手机记忆”的窗口尚未解决。

若重开在新绑定产生前失败，保留原绑定并显示既有错误提示，不先遗忘绑定再把界面当作新房间；已经创建并保存新绑定的部分成功路径仍使用该绑定及其截止点。

普通 ensure 实际创建新 Session 时也在发布前尝试同一个 bind-only 初始化；完整模式发送和任务 Host 的 ensure 入口都传实际 Owner 的 archive/control/history 三元组。已有绑定复用或 preset 重协商不重复初始化。初始化成功时，首次创建等待期间被 Stop 取消的用户请求虽不 prepare、不发送模型请求，之后的新看屏台词仍能进入已绑定手机归属的房间。初始化的 Dsh 错误不新增发送门槛，操作仍有效时保留新 ID，交由真实请求的原 prepare 路径处理；普通 prefs 保存 false 仍返回 live 绑定，只有 startNew 报保存失败。旧版不支持或明确初始化失败后被停止的部分状态不保证此窗口已闭合，也不新增自动恢复队列。

完整模式的「重新开始」先创建、配置并保存新绑定，再归档旧 Session。创建或配置期间离开该角色，仍按原 current 检查退休；原绑定没有被提前归档，回到该角色仍可使用。Host 可能已经创建了一个未绑定的新空 Session，这里不增加孤儿清理或绕过角色退休去发布。保存返回 false 时不归档旧房；正常新绑定保存成功后的归档失败继续抛出原 Host 错误，保留已保存的新房，由现有 Visit 的 fresh 分支完成清理。正常归档位于预设部分成功的 catch 外，不把归档错误当成预设失败再次保存或降级绑定。部分配置失败但新绑定已保存时仍尝试归档；若归档也发生 Dsh 错误，保留先前的配置错误。普通 ensure 的替换顺序保持原行为。

记忆抽取的可选前句补充也保留来源边界。新用户来源 id 为 `user:<当时主机会话或空>:<唯一值>`，重试保持原 id。只有同一手机会话、同一角色的紧邻前句，且双方 id 中的主机会话相同、原说话时间差在 0 至 30 分钟内，才补作回复背景；旧未标记用户 id 不猜测所属主机会话。已在待抽取队列里的台词仍是独立来源，不能仅因同批就当成用户正在回复它。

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

首次绑定的集成另走真实 HTTP prompt-context 路由与 `preparePhone`：旧的先追加顺序得到 409，正确顺序准备后追加，再以原 rpcId 提交实际 user。空卡与非空卡都断言同一 Session 的首次 provider 请求包含台词和原用户内容；屏幕回合的 `turn/end` 不得提前消耗该用户的手机记忆 lease。

RPC 用例还运行真实 Host/remote-client codecs、Gateway、SessionController 与 Peer，覆盖 owner/非 owner/缺 invocation、完整 preset、普通 queue/steer 来源不变、同一 Agent 幂等/排队和 resolve 期间 Peer 结束。普通 command admission 是显式 spy，屏幕写入仍由真实 Agent/JSONL 完成。`packages/dsh_remote/test/remote_client_test.dart` 的 screen 用例验证实际 Dart tunnel carrier 发出的精确信封与旧 codec 错误不 fallback；该测试中的远端是 fake Host，不是外部插件实测。

`app/test/companion/companion_agent_visit_test.dart` 的发送回归通过公开 Agent、实际本机 SQLite、持久绑定 provider 与真实 HTTP socket，控制 host 回执延迟和失败：检查手机记录先完成、失败后依次发送、切换主机时新链独立、旧完成不能提前释放新链，以及原绑定移除后待发台词丢弃。HTTP host 回执是夹具，不代替实际桥或设备；运行该文件需要 Flutter 环境。

桌面 Node 的验证不能代替 Android / OHOS 真机运行，也不代表 ArkTS、OHOS 全量门禁或 Flutter 测试已经运行。
