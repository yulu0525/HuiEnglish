import { common } from '@kit.AbilityKit';
import { VoiceRecognizer } from './VoiceRecognizer';

/**
 * 语音拾取的跨页面共享状态。
 *
 * 拾取可能从「语音拾取」页发起，用户返回工作台后仍在后台继续，
 * 因此拾取状态、计时与转写文本不放在页面 @State 里，而是写入 AppStorage：
 * 语音页读写这些字段，工作台首页据此展示「正在拾取 00:12」等实时状态。
 */
export class VoiceSession {
  static readonly KEY_RECORDING: string = 'aiVoiceRecording';
  static readonly KEY_RECOGNIZING: string = 'aiVoiceRecognizing';
  static readonly KEY_ELAPSED: string = 'aiVoiceElapsed';
  static readonly KEY_TEXT: string = 'aiVoiceText';
  static readonly KEY_ERROR: string = 'aiVoiceError';
  static readonly KEY_NOTICE: string = 'aiVoiceNotice';

  private static timer: number = -1;

  /** 初始化共享字段，并从底层识别器恢复真实状态（页面重建、从后台回到前台时调用） */
  static init(): void {
    AppStorage.setOrCreate<boolean>(VoiceSession.KEY_RECORDING, false);
    AppStorage.setOrCreate<boolean>(VoiceSession.KEY_RECOGNIZING, false);
    AppStorage.setOrCreate<number>(VoiceSession.KEY_ELAPSED, 0);
    AppStorage.setOrCreate<string>(VoiceSession.KEY_TEXT, '');
    AppStorage.setOrCreate<string>(VoiceSession.KEY_ERROR, '');
    AppStorage.setOrCreate<string>(VoiceSession.KEY_NOTICE, '');
    VoiceSession.syncFromRecognizer();
  }

  /** 以识别器实际运行状态校正共享字段与计时器 */
  static syncFromRecognizer(): void {
    const recording: boolean = AppStorage.get<boolean>(VoiceSession.KEY_RECORDING) === true;
    const recognizing: boolean = AppStorage.get<boolean>(VoiceSession.KEY_RECOGNIZING) === true;
    if (VoiceRecognizer.isRunning() && !VoiceRecognizer.isStopping()) {
      if (!recording) {
        AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, true);
        AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
      }
      AppStorage.set<number>(VoiceSession.KEY_ELAPSED, VoiceRecognizer.activeSeconds());
      VoiceSession.startTimer();
    } else if (recording && !recognizing) {
      // 识别器已不在运行：若不是「停止后等待生成文字」阶段，则复位
      AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, false);
      AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
      VoiceSession.stopTimer();
    }
  }

  /** 开始 / 停止拾取（停止后由回调生成文字并复位状态） */
  static async toggle(ctx: common.UIAbilityContext): Promise<void> {
    const recording: boolean = AppStorage.get<boolean>(VoiceSession.KEY_RECORDING) === true;
    const recognizing: boolean = AppStorage.get<boolean>(VoiceSession.KEY_RECOGNIZING) === true;
    if (recording && !recognizing) {
      AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, true);
      VoiceSession.stopTimer();
      VoiceRecognizer.stop();
      return;
    }
    if (recognizing) {
      return;
    }
    await VoiceSession.start(ctx);
  }

  static async start(ctx: common.UIAbilityContext): Promise<void> {
    const granted: boolean = await VoiceRecognizer.ensureMicrophonePermission(ctx);
    if (!granted) {
      AppStorage.set<string>(VoiceSession.KEY_ERROR,
        '未获得麦克风权限：请在系统设置中允许“慧英语”使用麦克风，或直接输入文字');
      return;
    }
    AppStorage.set<string>(VoiceSession.KEY_ERROR, '');
    AppStorage.set<string>(VoiceSession.KEY_NOTICE, '');
    AppStorage.set<string>(VoiceSession.KEY_TEXT, '');
    AppStorage.set<number>(VoiceSession.KEY_ELAPSED, 0);
    AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, true);
    AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
    try {
      await VoiceRecognizer.start({
        onPartial: (text: string): void => {
          AppStorage.set<string>(VoiceSession.KEY_TEXT, text);
        },
        onFinal: (text: string): void => {
          AppStorage.set<string>(VoiceSession.KEY_TEXT, text);
          AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, false);
          AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
          VoiceSession.stopTimer();
        },
        onError: (message: string): void => {
          AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, false);
          AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
          AppStorage.set<string>(VoiceSession.KEY_ERROR, message);
          VoiceSession.stopTimer();
        },
        onNotice: (message: string): void => {
          AppStorage.set<string>(VoiceSession.KEY_NOTICE, message);
        }
      }, ctx);
      if (VoiceRecognizer.isRunning() && !VoiceRecognizer.isStopping()) {
        VoiceSession.startTimer();
      }
    } catch (e) {
      const err: Error = e as Error;
      AppStorage.set<boolean>(VoiceSession.KEY_RECORDING, false);
      AppStorage.set<boolean>(VoiceSession.KEY_RECOGNIZING, false);
      AppStorage.set<string>(VoiceSession.KEY_ERROR,
        err.message !== undefined && err.message.length > 0 ? err.message : '语音识别启动失败，请直接输入文字');
      VoiceSession.stopTimer();
    }
  }

  /** 清空转写文本（保存成功后调用） */
  static clearText(): void {
    AppStorage.set<string>(VoiceSession.KEY_TEXT, '');
  }

  /** 清空错误与提示（保存成功后调用） */
  static clearFeedback(): void {
    AppStorage.set<string>(VoiceSession.KEY_ERROR, '');
    AppStorage.set<string>(VoiceSession.KEY_NOTICE, '');
  }

  private static startTimer(): void {
    if (VoiceSession.timer >= 0) {
      return;
    }
    AppStorage.set<number>(VoiceSession.KEY_ELAPSED, VoiceRecognizer.activeSeconds());
    VoiceSession.timer = setInterval((): void => {
      AppStorage.set<number>(VoiceSession.KEY_ELAPSED, VoiceRecognizer.activeSeconds());
    }, 1000);
  }

  private static stopTimer(): void {
    if (VoiceSession.timer >= 0) {
      clearInterval(VoiceSession.timer);
      VoiceSession.timer = -1;
    }
  }
}
