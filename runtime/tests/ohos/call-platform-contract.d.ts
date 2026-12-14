// Explicit host type surface only. These declarations are not SDK headers and
// cannot establish ArkTS/API-26/HAP compatibility or phone audio behavior.
declare module '@ohos.app.ability.common' {
  namespace common {
    interface UIAbilityContext {
      applicationInfo: { accessTokenId: number; name: string; };
      abilityInfo: { name: string; };
    }
  }
  export default common;
}
declare module '@ohos.app.ability.wantAgent' {
  export interface WantAgent {}
  namespace wantAgent {
    enum OperationType { START_ABILITY = 2 }
    enum WantAgentFlags { CONSTANT_FLAG = 1 }
    interface WantAgentInfo {
      wants: Array<{ bundleName: string; abilityName: string; }>;
      requestCode: number;
      actionType: OperationType;
      actionFlags: WantAgentFlags[];
    }
    function getWantAgent(info: WantAgentInfo): Promise<WantAgent>;
  }
  export default wantAgent;
}
declare module '@ohos.resourceschedule.backgroundTaskManager' {
  import common from '@ohos.app.ability.common';
  import { WantAgent } from '@ohos.app.ability.wantAgent';
  namespace backgroundTaskManager {
    enum BackgroundTaskMode {
      MODE_AUDIO_PLAYBACK = 2,
      MODE_AUDIO_RECORDING = 3,
      MODE_TASK_KEEPING = 9,
    }
    enum BackgroundTaskSubmode {
      SUBMODE_NORMAL_NOTIFICATION = 2,
    }
    interface ContinuousTaskCancelInfo { id: number; }
    interface ContinuousTaskSuspendInfo { continuousTaskId: number; }
    interface ContinuousTaskNotification { continuousTaskId?: number; }
    class ContinuousTaskRequest {
      backgroundTaskModes: BackgroundTaskMode[];
      backgroundTaskSubmodes: BackgroundTaskSubmode[];
      wantAgent?: WantAgent;
    }
    function startBackgroundRunning(
      context: common.UIAbilityContext,
      request: ContinuousTaskRequest,
    ): Promise<ContinuousTaskNotification>;
    function stopBackgroundRunning(context: common.UIAbilityContext, continuousTaskId?: number): Promise<void>;
    function on(type: 'continuousTaskCancel', callback: (info: ContinuousTaskCancelInfo) => void): void;
    function off(type: 'continuousTaskCancel', callback: (info: ContinuousTaskCancelInfo) => void): void;
    function on(type: 'continuousTaskSuspend', callback: (info: ContinuousTaskSuspendInfo) => void): void;
    function off(type: 'continuousTaskSuspend', callback: (info: ContinuousTaskSuspendInfo) => void): void;
  }
  export default backgroundTaskManager;
}
declare module '@ohos.abilityAccessCtrl' {
  namespace abilityAccessCtrl {
    enum GrantStatus { PERMISSION_GRANTED = 0 }
    interface AtManager { checkAccessToken(token: number, permission: string): Promise<GrantStatus>; }
    function createAtManager(): AtManager;
  }
  export default abilityAccessCtrl;
}
declare module '@ohos.systemDateTime' {
  namespace systemDateTime {
    enum TimeType { STARTUP = 0 }
    function getUptime(type: TimeType, isNanoseconds: boolean): number;
  }
  export default systemDateTime;
}
declare module '@ohos.window' {
  import common from '@ohos.app.ability.common';
  namespace window {
    interface WindowProperties { isKeepScreenOn: boolean; }
    interface Window {
      getWindowProperties(): WindowProperties;
      setWindowKeepScreenOn(on: boolean): Promise<void>;
    }
    function getLastWindow(context: common.UIAbilityContext): Promise<Window>;
  }
  export default window;
}
declare module '@kit.BasicServicesKit' {
  export interface BusinessError extends Error { code: number; }
}
