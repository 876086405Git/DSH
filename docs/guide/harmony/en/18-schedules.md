# Automations

Send an instruction to a conversation automatically on a schedule — once, daily, or on a recurring rule. Automations run on the host and follow the host's time zone.

<!-- nav: catalogAllFeatures,catalogSchedules -->
`All features › Automations` · [Open](dshgo://open/schedules)

Filter the list by **Active** or **Ended**, or search by name, instruction or rule. Each row shows its rule and next run (or last run once ended).

## Creating and editing

Tap **New** and enter the name, instruction and schedule (requires an open conversation; some conversations such as subagents cannot receive automations). Open a task to inspect its rule, instruction and run history, or to **Edit**, **Run now** or delete it; ended tasks cannot be edited.

## Separate authorization

With the patched bundled engine, creating a task or changing its name, instructions or timing always requires separate confirmation:

- The confirmation card shows the full instruction, rule, time zone and resolved trigger time; review it, select "授权 / Authorize", and submit. **Full access**, **Auto review** and chat-wide auto-approval cannot bypass this check.
- Saving from the editor shows the card there; tasks proposed by the AI in chat are confirmed in that chat.
- Rejection, a 2-minute timeout, an unavailable confirmation UI or a trigger time already in the past leaves the change unsaved and the existing task intact. Leaving the editor or switching hosts tries to reject pending requests (it cannot undo an operation already confirmed by another client).
- Authorization applies only to the displayed task, does not change the target chat's permissions, and does not retroactively authorize older tasks (review and delete unrecognized tasks). Remote hosts need the same engine fix to enforce this check.

## Notes

- A due task runs in the conversation that created it; if that conversation is deleted or the host no longer supports it, it will not run.
- Times follow the host's time zone; tasks remain on the host where they were created.
- On HarmonyOS, on-device tasks fire only while the app is running and won't trigger while suspended (also noted above the list). Put time-critical tasks in a remote-host conversation.
