// Continuous background task lease (audioRecording + audioPlayback) for an active voice call.
import common from '@ohos.app.ability.common';
import wantAgent, { WantAgent } from '@ohos.app.ability.wantAgent';
import backgroundTaskManager from '@ohos.resourceschedule.backgroundTaskManager';

export class OhosSpeechCallBackground {
  private readonly context: common.UIAbilityContext;
  private readonly onRevoked: () => void;
  private live: boolean = true;
  private listening: boolean = false;
  private taskId: number | null = null;
  private readonly earlyStops: Map<number, boolean> = new Map<number, boolean>();
  private readonly onCancel = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => this.unavailable(info.id, true);
  private readonly onSuspend = (info: backgroundTaskManager.ContinuousTaskSuspendInfo): void => this.unavailable(info.continuousTaskId, false);

  constructor(context: common.UIAbilityContext, onRevoked: () => void) {
    this.context = context;
    this.onRevoked = onRevoked;
  }

  async start(): Promise<boolean> {
    try {
      const agent: WantAgent = await wantAgent.getWantAgent({
        wants: [{
          bundleName: this.context.applicationInfo.name,
          abilityName: this.context.abilityInfo.name
        }],
        requestCode: 0,
        actionType: wantAgent.OperationType.START_ABILITY,
        actionFlags: [wantAgent.WantAgentFlags.CONSTANT_FLAG]
      });
      if (!this.live) return false;
      backgroundTaskManager.on('continuousTaskCancel', this.onCancel);
      this.listening = true;
      backgroundTaskManager.on('continuousTaskSuspend', this.onSuspend);
      const request = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [
        backgroundTaskManager.BackgroundTaskMode.MODE_AUDIO_RECORDING,
        backgroundTaskManager.BackgroundTaskMode.MODE_AUDIO_PLAYBACK
      ];
      request.backgroundTaskSubmodes = [
        backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION,
        backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION
      ];
      request.wantAgent = agent;
      const result = await backgroundTaskManager.startBackgroundRunning(this.context, request);
      const id = result.continuousTaskId;
      if (id === undefined || id < 0) {
        this.stop();
        return false;
      }
      if (!this.live) {
        this.stopTask(id);
        return false;
      }
      this.taskId = id;
      const earlyStop: boolean | undefined = this.earlyStops.get(id);
      this.earlyStops.clear();
      if (earlyStop !== undefined) {
        this.stop(earlyStop);
        return false;
      }
      return true;
    } catch (_) {
      this.stop();
      return false;
    }
  }

  private unavailable(id: number, cancelled: boolean): void {
    if (!this.live) return;
    if (this.taskId === id) {
      this.stop(cancelled);
      this.onRevoked();
    } else if (this.taskId === null) {
      this.earlyStops.set(id, cancelled);
    }
  }

  stop(cancelled: boolean = false): void {
    if (!this.live) return;
    this.live = false;
    const id: number | null = this.taskId;
    this.taskId = null;
    if (id !== null && !cancelled) this.stopTask(id);
    this.earlyStops.clear();
    if (this.listening) {
      this.listening = false;
      try { backgroundTaskManager.off('continuousTaskCancel', this.onCancel); } catch (_) {}
      try { backgroundTaskManager.off('continuousTaskSuspend', this.onSuspend); } catch (_) {}
    }
  }

  private stopTask(id: number): void {
    backgroundTaskManager.stopBackgroundRunning(this.context, id).catch((): void => {});
  }
}
