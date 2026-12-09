# 伙伴串门与名片的失败提示

名片草拟和串门都在发起方手机上调用模型。一次串门只有两封明信片都写好，控制器才能收取结果。串门中断时，主人下次可以重新发起一次。

下表说明名片草拟和串门生成阶段的失败与中断。

| 发起方可观察到的情况 | 结果 | 建议中文 | English |
|---|---|---|---|
| 本机没有配置模型密钥，发送前发现 | `noModel`，零请求 | 给伙伴配好模型，她就能出门了。 | Set up a model so she can head out. |
| 鉴权失败或传输层报告模型配置有误 | `noModel` | 先在设置里配好模型，她才能出门 | Set up a model in Settings first, so she can go out |
| 草拟名片时供应商拒答，或两次都没得到可读取的名片 | `noModel` | 这次没写好。再试一次，也可以检查模型设置。 | She couldn't finish writing this time. Try again or check the model settings. |
| 串门的同一步连续两次缺字段、JSON 不完整或仍用了禁止的自述口吻 | `visitFailed`，无明信片 | 她半路折回来了，晚点再出门试试 | She turned back halfway. Try again a little later. |
| 串门时供应商明确拒答，或报告请求过大（HTTP 413） | `visitFailed`，无明信片 | 她半路折回来了，晚点再出门试试 | She turned back halfway. Try again a little later. |
| 无网络、连接超时、回复中途断开、已开始的流内报错，或模型服务暂不可用 | `offline` | 她在半路迷了路，等一会儿再去吧。 | She lost her way. Let her try again in a little while. |
| HTTP 429，或首个非心跳事件即为供应商过载或限流错误 | `rateLimited` | 现在有些拥挤，过会儿再出门吧。 | It's a little crowded. She can head out again later. |
| 名片或串门文案脱敏后仍有可疑私密字段 | `privateText` | 好像写进了私人的事，换句话再试试。 | Something personal slipped in. Rephrase it and try again. |
| 主人主动取消，控制器仍持有这趟出门的取消信号 | `VisitCancelled` | 收起这趟出门的进行中状态，不弹网络或配置错误。 | Clear the outing indicator quietly. |
| 进程已经终止 | 操作没有机会返回 Dart 异常 | 再打开小屋时由控制器恢复持久状态。 | Restore the saved outing state when the room reopens. |

一次正常串门先写对白，再写两封信，共两次模型请求。某一步需要更正时，只重试该步一次。对白已成功而收尾需要更正时，沿用原来的台词和礼物。两步都更正时一共发出四次请求。完整和部分用量按每次实际请求收到的回执记录。进程终止或链路中断可能导致回执不完整。

完整结束的 `max_tokens` 回复仍按 JSON 和字段验收：有效就收下，格式无效则按既有规则只纠正当前步骤一次。

对白最多保留前四轮，每轮依次收一条客人和一条主人台词，每条按 120 个扩展字素截断。一条台词可以有多句。归家报告最多取四项，给邻居主人的明信片最多取三项，能读出的非空短报告也可收下。礼物名称由对白产生，收尾信里可以省略。空手串门沿用本机语言的空手标签。

公开名片读取、收信和投递等非模型请求也可能返回 `offline` 或 `rateLimited`；不能仅凭失败枚举判断模型请求是否发出或是否已收到用量回执。

`dailyCapReached` 按本机当日对该邻居已完成的串门次数判断；生成失败不记作完成，完成后的投递失败不撤销完成记录。名片草拟沿用原有格式重试与错误映射。
