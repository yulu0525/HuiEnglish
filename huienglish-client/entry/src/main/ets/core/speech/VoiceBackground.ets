import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';

const STATUS_NOTIFICATION_ID: number = 20261219;

/**
 * 语音拾取的后台保障与息屏状态提示：
 * 1. 申请 AUDIO_RECORDING 类型的连续任务（需 ohos.permission.KEEP_BACKGROUND_RUNNING 与 audioRecording 后台模式），
 *    让麦克风采集与识别在切到后台、屏幕熄灭后继续运行；
 * 2. 发布/更新「正在语音拾取」常驻状态通知，锁屏与通知栏都能看到已持续拾取时长及操作提示。
 * 任一能力不可用时降级为前台拾取，并通过返回值给出明确提示。
 */
export class VoiceBackground {
  private static started: boolean = false;
  private static backgroundActive: boolean = false;
  private static agent: WantAgent | null = null;
  private static ctx: common.UIAbilityContext | null = null;
  private static lastText: string = '';
  private static publishing: boolean = false;
  private static stoppingPromise: Promise<void> | null = null;

  static isBackgroundActive(): boolean {
    return VoiceBackground.backgroundActive;
  }

  /** 开启后台连续任务与状态通知，返回非空字符串表示降级提示 */
  static async start(ctx: common.UIAbilityContext): Promise<string> {
    // 等待上一次停止流程结束，避免旧任务停止时把新任务一起关掉
    if (VoiceBackground.stoppingPromise !== null) {
      try {
        await VoiceBackground.stoppingPromise;
      } catch (e) {
        console.warn('[VoiceBackground] wait previous stop failed');
      }
    }
    if (VoiceBackground.started) {
      return '';
    }
    VoiceBackground.started = true;
    VoiceBackground.ctx = ctx;
    VoiceBackground.lastText = '';
    let warning: string = '';

    // 通知未授权时尝试引导开启（后台任务状态通知与息屏状态都依赖通知）
    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        try {
          await notificationManager.requestEnableNotification(ctx);
        } catch (e) {
          const err: BusinessError = e as BusinessError;
          console.warn(`[VoiceBackground] requestEnableNotification failed: ${err.code} ${err.message}`);
        }
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceBackground] check notification failed: ${err.code} ${err.message}`);
    }

    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{
          bundleName: ctx.abilityInfo.bundleName,
          abilityName: ctx.abilityInfo.name
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      VoiceBackground.agent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, ['audioRecording'], VoiceBackground.agent);
      VoiceBackground.backgroundActive = true;
      console.info('[VoiceBackground] continuous task started: audioRecording');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceBackground] startBackgroundRunning failed: ${err.code} ${err.message}`);
      if (err.code === 201) {
        warning = '缺少后台运行权限，息屏后语音拾取可能中断';
      } else if (err.code === 9800006) {
        warning = '未开启应用通知，息屏后语音拾取可能中断；请在系统设置中允许“慧英语”通知';
      } else {
        warning = '未能开启后台持续拾取，息屏后语音拾取可能中断；请允许应用通知后重试';
      }
    }

    // 创建服务提醒类通知槽（已存在会失败，忽略即可）
    try {
      await notificationManager.addSlot(notificationManager.SlotType.SERVICE_INFORMATION);
    } catch (e) {
      console.info('[VoiceBackground] addSlot skipped');
    }

    await VoiceBackground.updateStatus(0);
    return warning;
  }

  /** 更新「正在语音拾取」状态通知（按文案去重，避免高频重复发布） */
  static async updateStatus(elapsedSeconds: number): Promise<void> {
    if (!VoiceBackground.started || VoiceBackground.publishing) {
      return;
    }
    const clock: string = VoiceBackground.clockLabel(elapsedSeconds);
    const text: string = `已持续拾取 ${clock} · 短暂停顿不会结束，回到应用点「停止」才结束`;
    if (text === VoiceBackground.lastText) {
      return;
    }
    VoiceBackground.lastText = text;
    const request: notificationManager.NotificationRequest = {
      id: STATUS_NOTIFICATION_ID,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: '慧英语正在语音拾取',
          text: text,
          additionalText: '点击回到应用'
        }
      },
      wantAgent: VoiceBackground.agent !== null ? VoiceBackground.agent : undefined,
      isOngoing: true
    };
    VoiceBackground.publishing = true;
    try {
      await notificationManager.publish(request);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceBackground] publish status failed: ${err.code} ${err.message}`);
    } finally {
      VoiceBackground.publishing = false;
    }
  }

  /** 结束后台任务并移除状态通知（串行执行，避免与下一次 start 竞争） */
  static stop(): void {
    if (!VoiceBackground.started && !VoiceBackground.backgroundActive) {
      return;
    }
    VoiceBackground.stoppingPromise = VoiceBackground.runStop();
  }

  private static async runStop(): Promise<void> {
    VoiceBackground.started = false;
    VoiceBackground.lastText = '';
    try {
      await notificationManager.cancel(STATUS_NOTIFICATION_ID);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceBackground] cancel status failed: ${err.code} ${err.message}`);
    }
    const ctx: common.UIAbilityContext | null = VoiceBackground.ctx;
    if (VoiceBackground.backgroundActive && ctx !== null) {
      try {
        await backgroundTaskManager.stopBackgroundRunning(ctx);
        console.info('[VoiceBackground] continuous task stopped');
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        console.warn(`[VoiceBackground] stopBackgroundRunning failed: ${err.code} ${err.message}`);
      }
    }
    VoiceBackground.backgroundActive = false;
    VoiceBackground.agent = null;
    VoiceBackground.ctx = null;
    VoiceBackground.stoppingPromise = null;
  }

  private static clockLabel(seconds: number): string {
    const safe: number = seconds > 0 ? Math.floor(seconds) : 0;
    const minutes: number = Math.floor(safe / 60);
    const secs: number = safe % 60;
    const mm: string = minutes < 10 ? `0${minutes}` : `${minutes}`;
    const ss: string = secs < 10 ? `0${secs}` : `${secs}`;
    return `${mm}:${ss}`;
  }
}
