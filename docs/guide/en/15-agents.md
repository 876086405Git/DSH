# Subagents and agent teams

When a task grows complex, the AI can delegate parts to subagents or coordinate several agents as a team. You can track progress and tasks in the app and tap any conversation to continue it.

## Subagents

A subagent is a child conversation launched from the current chat with its own context and tools. The chat header shows a **Subagents** capsule with the count, and its indicator breathes while any subagent is running.

Tap the capsule to view the lineage tree of tasks and states, and tap a row to open that conversation. If none were sent, it shows **No subagents sent**.

## Finding subagents

- Chat header capsule: shows the team when Agent Teams is on, otherwise the number of subagents sent.
- **Subagents** in All features: opens **Chat details** directly on the subagents tab.

<!-- nav: chatChats,catalogAllFeatures,catalogSubagents -->
`Chats › All features › Subagents`

<!-- nav: chatChats,catalogAllFeatures,catalogChatDetails -->
`Chats › All features › Chat details`

## Moving between a parent and its subagents

A subagent conversation is titled with its assigned task; the top-left back button names the parent chat and returns to it. Subagent conversations follow the parent chat's model settings and hide the model picker.

## Agent teams

A team lets multiple agents in one lead chat divide work on a shared task board.

<!-- nav: chatChats,catalogAllFeatures,catalogAgentTeam -->
`Chats › All features › Agent team` · [Open](dshgo://open/agent-team)

The page has three tabs — **Members**, **Tasks** and **Messages**:

- **Members**: the lead chat is marked **Owner** and the active chat **Current**. On newer hosts, the list includes the lead and its direct, resumable subagents, not one-shot or external tasks. Tap a member to open their conversation.
- **Tasks**: grouped by **To do**, **In progress** and **Done**. Tap a task to inspect state (**Ready to start**, **Waiting on dependencies**, **In progress**, **Completed**), **Dependencies** and **Write scopes** (flags **Overlapping write scopes** when two collide).
- **Messages**: messages exchanged between members; tap to read in full, or **Retry** if some couldn't be loaded.

## Turning the team on or off

Agent teams are a host engine capability. On hosts that support per-chat team switching (DSH 0.3.0 and later), tap **Turn on team mode** or **Turn off team mode** right on the team page for the current chat; turning it off keeps earlier teammates and tasks intact so you can turn it back on anytime. On older hosts where the host switch is off, the page says **Agent team is off** and offers **Turn on team**; when unsupported it says **No agent team on this host**; it cannot be turned on in Safe mode. Without an open chat it asks you to **Open a chat first**, and load failures show **Couldn’t load the team** with **Retry**.

Ask the AI in a chat to form a team and assign work on the task board.

## Subagent settings

<!-- nav: commonSettings,engineSettingsTitle,engineSubagentTitle -->
`Settings › Engine parameters › Subagent` · [Open](dshgo://open/subagent-settings)

- **Limits**: set maximum delegation depth and concurrent subagent count.
- **Model selection**: restrict which models subagents may use (**Keep at least one model**; **Add provider** first if none exist).

## Things to know

- Team availability depends on the current host's engine and is disabled in Safe mode.
- Subagents belong to their parent chat: deleting the parent deletes its subagent conversations too.
- Data comes from the active host; while offline, the team page shows an offline notice.
