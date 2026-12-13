// 「时间到」 of a live card's countdown (lib/notify/timer_alarms.dart): `scheduleTimer` /
// `cancelTimer` on `dsh/notify`. A system agent reminder rings while the app is frozen or
// gone. It needs PUBLISH_AGENT_REMINDER, which only non-store packages request
// (tooling/ohos/hap-distribution.py); refused, the card still says 时间到 on screen.
import notificationManager from '@ohos.notificationManager';
import reminderAgentManager from '@ohos.reminderAgentManager';

// Below the phone tool's reminders (PhoneReminders.ets, from 1500000000).
const FIRST_ID = 1400000000;

export class TimerReminders {
  // Timer id to system reminder id, for this process: a restart forgets its timers too.
  private static reminders: Map<string, number> = new Map<string, number>();

  static async schedule(id: string, atMs: number, title: string, text: string,
    bundleName: string, abilityName: string): Promise<void> {
    await TimerReminders.cancel(id);
    // A reminder left by an earlier process keeps its notification id.
    const used = new Set<number>();
    const valid = await reminderAgentManager.getAllValidReminders();
    valid.forEach((item: reminderAgentManager.ReminderInfo): void => {
      const n = item.reminderReq.notificationId;
      if (n !== undefined) used.add(n);
    });
    let notificationId = FIRST_ID;
    while (used.has(notificationId)) notificationId++;
    const request: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: Math.max(1, Math.round((atMs - Date.now()) / 1000)),
      title: title, content: text, notificationId: notificationId,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION
    };
    // A reminder's tap can't carry the signed route NotifyPlugin checks: it opens the app.
    if (bundleName !== '' && abilityName !== '') request.wantAgent = { pkgName: bundleName, abilityName: abilityName };
    TimerReminders.reminders.set(id, await reminderAgentManager.publishReminder(request));
  }

  static async cancel(id: string): Promise<void> {
    const reminder = TimerReminders.reminders.get(id);
    if (reminder === undefined) return;
    TimerReminders.reminders.delete(id);
    try {
      await reminderAgentManager.cancelReminder(reminder);
    } catch (error) {
      // It already rang: there is nothing left to withdraw.
    }
  }
}
