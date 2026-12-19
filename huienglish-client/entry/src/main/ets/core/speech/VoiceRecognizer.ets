import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions, PermissionRequestResult } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { VoiceBackground } from './VoiceBackground';

export interface VoiceRecognizerListener {
  onPartial: (text: string) => void;
  onFinal: (text: string) => void;
  onError: (message: string) => void;
  /** 非致命提示（例如未开启后台持续拾取、无通知权限），不影响继续拾取 */
  onNotice?: (message: string) => void;
}

/**
 * 语音拾取 → 语音转文字（HarmonyOS Core Speech Kit 离线中文识别 + AudioCapturer 采集 16k PCM）。
 *
 * 连续拾取策略：
 * - 使用长语音模式（recognizerMode = long，支持最长 8 小时），只有调用 stop() 才结束；
 * - 若引擎因停顿 / 单段上限自动回调 onComplete，不结束会话，保留已识别文本并自动重建识别会话继续拾音，
 *   重建期间缓存音频（最多约 2 秒）随后补写，避免停顿后的开头被截掉；
 * - 通过 AUDIO_RECORDING 后台连续任务与常驻状态通知，保证息屏后继续拾取并在锁屏 / 通知栏展示状态；
 * - 用户手动停止时调用 finish() 输出最终文本，并用兜底定时器防止个别机型不回调 onComplete。
 * 识别引擎要求每次 writeAudio 为 640 / 1280 字节，因此对采集流做 1280 字节分片缓冲。
 */
export class VoiceRecognizer {
  private static engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private static capturer: audio.AudioCapturer | null = null;
  private static sessionId: string = '';
  private static running: boolean = false;
  private static stopping: boolean = false;
  private static restarting: boolean = false;
  private static creating: boolean = false;
  private static finalized: string = '';
  private static pending: Uint8Array = new Uint8Array(0);
  private static listener: VoiceRecognizerListener | null = null;
  private static stopTimer: number = -1;
  private static restartTimer: number = -1;
  private static tickTimer: number = -1;
  private static startAt: number = 0;
  private static sessionStartedAt: number = 0;
  private static restartAttempts: number = 0;
  private static lastNoticeSec: number = -1;
  private static generation: number = 0;

  private static readonly CHUNK_BYTES: number = 1280;
  private static readonly MAX_PENDING_BYTES: number = 64000;
  private static readonly MAX_RESTART_ATTEMPTS: number = 3;
  private static readonly STOP_FALLBACK_MS: number = 3000;
  private static readonly TICK_MS: number = 1000;

  static isRunning(): boolean {
    return VoiceRecognizer.running;
  }

  static isStopping(): boolean {
    return VoiceRecognizer.stopping;
  }

  /** 本次拾取已持续的秒数（供页面恢复显示与状态通知使用） */
  static activeSeconds(): number {
    if (VoiceRecognizer.startAt <= 0) {
      return 0;
    }
    const diff: number = Date.now() - VoiceRecognizer.startAt;
    return diff > 0 ? Math.floor(diff / 1000) : 0;
  }

  /** 申请麦克风权限（首次会弹系统授权框） */
  static async ensureMicrophonePermission(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const permissions: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const result: PermissionRequestResult = await atManager.requestPermissionsFromUser(ctx, permissions);
      return result.authResults.length > 0 && result.authResults[0] === 0;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceRecognizer] request microphone permission failed: ${err.code} ${err.message}`);
      return false;
    }
  }

  /** 开始持续拾音并实时回调识别文本，仅在用户调用 stop() 后结束 */
  static async start(listener: VoiceRecognizerListener, ctx: common.UIAbilityContext): Promise<void> {
    if (VoiceRecognizer.running || VoiceRecognizer.creating) {
      return;
    }
    VoiceRecognizer.generation += 1;
    const gen: number = VoiceRecognizer.generation;
    VoiceRecognizer.listener = listener;
    VoiceRecognizer.finalized = '';
    VoiceRecognizer.pending = new Uint8Array(0);
    VoiceRecognizer.stopping = false;
    VoiceRecognizer.restarting = false;
    VoiceRecognizer.restartAttempts = 0;
    VoiceRecognizer.lastNoticeSec = -1;
    VoiceRecognizer.startAt = Date.now();
    VoiceRecognizer.sessionId = VoiceRecognizer.newSessionId();
    VoiceRecognizer.creating = true;
    try {
      if (VoiceRecognizer.stopping) {
        VoiceRecognizer.abortPendingStart();
        return;
      }

      const engine: speechRecognizer.SpeechRecognitionEngine = await VoiceRecognizer.createEngine();
      if (gen !== VoiceRecognizer.generation) {
        VoiceRecognizer.shutdownEngineQuietly(engine);
        return;
      }
      if (VoiceRecognizer.stopping) {
        VoiceRecognizer.shutdownEngineQuietly(engine);
        VoiceRecognizer.abortPendingStart();
        return;
      }
      VoiceRecognizer.engine = engine;
      VoiceRecognizer.sessionStartedAt = Date.now();
      VoiceRecognizer.startListeningOnEngine(engine);

      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      };
      const capturer: audio.AudioCapturer = await audio.createAudioCapturer({
        streamInfo: streamInfo,
        capturerInfo: capturerInfo
      });
      if (gen !== VoiceRecognizer.generation) {
        VoiceRecognizer.releaseCapturerQuietly(capturer);
        return;
      }
      if (VoiceRecognizer.stopping) {
        VoiceRecognizer.releaseCapturerQuietly(capturer);
        VoiceRecognizer.abortPendingStart();
        return;
      }
      VoiceRecognizer.capturer = capturer;
      capturer.on('readData', (buffer: ArrayBuffer): void => {
        VoiceRecognizer.onAudio(buffer);
      });
      VoiceRecognizer.running = true;
      VoiceRecognizer.creating = false;
      await capturer.start();
      if (gen !== VoiceRecognizer.generation) {
        return;
      }
      if (VoiceRecognizer.stopping) {
        VoiceRecognizer.handleCompleteAfterStop();
        return;
      }
      VoiceRecognizer.startTicker();

      // 采集已实际开始后再申请后台连续任务（AUDIO_RECORDING）与息屏状态通知，
      // 通过系统对音频录制任务的校验；失败仅提示降级，不影响前台继续拾取
      let warning: string = '';
      try {
        warning = await VoiceBackground.start(ctx);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        console.warn(`[VoiceRecognizer] background start failed: ${err.code} ${err.message}`);
        warning = '未能开启后台持续拾取，息屏后语音拾取可能中断';
      }
      if (gen !== VoiceRecognizer.generation) {
        VoiceBackground.stop();
        return;
      }
      if (VoiceRecognizer.stopping) {
        VoiceRecognizer.handleCompleteAfterStop();
        return;
      }
      if (warning.length > 0) {
        VoiceRecognizer.notifyNotice(warning);
      }
      VoiceRecognizer.refreshNotificationIfNeeded();
    } catch (e) {
      if (gen !== VoiceRecognizer.generation) {
        return;
      }
      const err: BusinessError = e as BusinessError;
      console.error(`[VoiceRecognizer] start failed: ${err.code} ${err.message}`);
      VoiceRecognizer.creating = false;
      VoiceRecognizer.running = false;
      VoiceRecognizer.listener = null;
      VoiceRecognizer.cleanup();
      throw new Error('语音识别启动失败，请检查麦克风权限或稍后重试');
    }
  }

  /** 用户手动停止：结束采集并等待引擎输出最终文本；只有调用本方法才会结束拾取 */
  static stop(): void {
    if (VoiceRecognizer.stopping) {
      return;
    }
    if (!VoiceRecognizer.running && !VoiceRecognizer.creating) {
      return;
    }
    VoiceRecognizer.stopping = true;
    VoiceRecognizer.restarting = false;
    VoiceRecognizer.stopTicker();
    if (VoiceRecognizer.restartTimer >= 0) {
      clearTimeout(VoiceRecognizer.restartTimer);
      VoiceRecognizer.restartTimer = -1;
    }
    if (VoiceRecognizer.creating && !VoiceRecognizer.running) {
      // 启动过程中的停止请求由 start() 在下一个检查点收尾
      return;
    }
    VoiceRecognizer.finishCapture();
  }

  /** 取消本次识别，不回调结果 */
  static cancel(): void {
    const engine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    if (engine !== null && VoiceRecognizer.running) {
      try {
        engine.cancel(VoiceRecognizer.sessionId);
      } catch (e) {
        console.warn(`[VoiceRecognizer] cancel failed: ${JSON.stringify(e)}`);
      }
    }
    VoiceRecognizer.generation += 1;
    VoiceRecognizer.listener = null;
    VoiceRecognizer.creating = false;
    VoiceRecognizer.cleanup();
  }

  // ------------------------------------------------------------ 引擎与采集

  private static newSessionId(): string {
    return `ws${Date.now()}n${Math.floor(Math.random() * 100000)}`;
  }

  private static async createEngine(): Promise<speechRecognizer.SpeechRecognitionEngine> {
    const createParams: speechRecognizer.CreateEngineParams = {
      language: 'zh-CN',
      online: 1,
      extraParams: {
        'locate': 'CN',
        // 长语音模式：支持长时间持续拾取（最长 8 小时），由 finish 主动结束
        'recognizerMode': 'long'
      }
    };
    const engine: speechRecognizer.SpeechRecognitionEngine = await speechRecognizer.createEngine(createParams);
    engine.setListener({
      onStart: (sessionId: string, eventMessage: string): void => {
        console.info(`[VoiceRecognizer] onStart ${sessionId} ${eventMessage}`);
      },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string): void => {
        if (sessionId === VoiceRecognizer.sessionId) {
          VoiceRecognizer.onEngineEvent(eventCode, eventMessage);
        }
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        if (sessionId === VoiceRecognizer.sessionId) {
          VoiceRecognizer.handleResult(result);
        }
      },
      onComplete: (sessionId: string, eventMessage: string): void => {
        if (sessionId === VoiceRecognizer.sessionId) {
          VoiceRecognizer.onSessionComplete(eventMessage);
        }
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string): void => {
        if (sessionId === VoiceRecognizer.sessionId) {
          VoiceRecognizer.onEngineError(errorCode, errorMessage);
        }
      }
    });
    return engine;
  }

  private static startListeningOnEngine(engine: speechRecognizer.SpeechRecognitionEngine): void {
    const startParams: speechRecognizer.StartParams = {
      sessionId: VoiceRecognizer.sessionId,
      audioInfo: {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16,
        extraParams: { 'online': 1 }
      },
      extraParams: { 'online': 1 }
    };
    engine.startListening(startParams);
  }

  private static onEngineEvent(eventCode: number, eventMessage: string): void {
    // 1: 检测到说话开始；3: 检测到说话停顿结束。停顿只用于事件通知，不结束拾取
    if (eventCode === 1) {
      VoiceRecognizer.restartAttempts = 0;
    }
    console.info(`[VoiceRecognizer] onEvent ${eventCode} ${eventMessage}`);
  }

  private static onAudio(buffer: ArrayBuffer): void {
    if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
      return;
    }
    const source: Uint8Array = new Uint8Array(buffer);
    if (source.length === 0) {
      return;
    }
    VoiceRecognizer.appendPending(source);
    const engine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    if (engine === null || VoiceRecognizer.restarting) {
      // 会话重建期间保留最近约 2 秒音频，重建完成后补写
      return;
    }
    VoiceRecognizer.writePending();
    VoiceRecognizer.refreshNotificationIfNeeded();
  }

  private static appendPending(source: Uint8Array): void {
    const pending: Uint8Array = VoiceRecognizer.pending;
    let merged: Uint8Array = source;
    if (pending.length > 0) {
      merged = new Uint8Array(pending.length + source.length);
      merged.set(pending, 0);
      merged.set(source, pending.length);
    }
    if (merged.length > VoiceRecognizer.MAX_PENDING_BYTES) {
      merged = merged.slice(merged.length - VoiceRecognizer.MAX_PENDING_BYTES);
    }
    VoiceRecognizer.pending = merged;
  }

  private static writePending(): void {
    const engine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    if (engine === null || VoiceRecognizer.restarting || VoiceRecognizer.stopping) {
      return;
    }
    const buffer: Uint8Array = VoiceRecognizer.pending;
    if (buffer.length < VoiceRecognizer.CHUNK_BYTES) {
      return;
    }
    let offset: number = 0;
    try {
      while (buffer.length - offset >= VoiceRecognizer.CHUNK_BYTES) {
        const chunk: Uint8Array = buffer.slice(offset, offset + VoiceRecognizer.CHUNK_BYTES);
        engine.writeAudio(VoiceRecognizer.sessionId, chunk);
        offset += VoiceRecognizer.CHUNK_BYTES;
      }
    } catch (e) {
      console.warn(`[VoiceRecognizer] writeAudio failed: ${JSON.stringify(e)}`);
    }
    VoiceRecognizer.pending = buffer.slice(offset);
  }

  // ------------------------------------------------------------ 识别结果与自动续接

  private static handleResult(result: speechRecognizer.SpeechRecognitionResult): void {
    if (VoiceRecognizer.listener === null) {
      return;
    }
    const incoming: string = typeof result.result === 'string' ? result.result.trim() : '';
    if (incoming.length === 0) {
      return;
    }
    VoiceRecognizer.restartAttempts = 0;
    if (result.isFinal) {
      VoiceRecognizer.finalized = VoiceRecognizer.mergeText(VoiceRecognizer.finalized, incoming);
      VoiceRecognizer.notifyPartial(VoiceRecognizer.finalized);
    } else {
      const preview: string = VoiceRecognizer.mergeText(VoiceRecognizer.finalized, incoming);
      VoiceRecognizer.notifyPartial(preview);
    }
  }

  /** 引擎自动完成（停顿 / 单段上限）：未手动停止时静默重建会话继续拾取 */
  private static onSessionComplete(eventMessage: string): void {
    if (!VoiceRecognizer.running) {
      return;
    }
    if (VoiceRecognizer.stopping) {
      VoiceRecognizer.handleCompleteAfterStop();
      return;
    }
    console.info(`[VoiceRecognizer] session completed while listening (${eventMessage}), auto continue`);
    if (Date.now() - VoiceRecognizer.sessionStartedAt < 1500) {
      VoiceRecognizer.restartAttempts += 1;
    } else {
      VoiceRecognizer.restartAttempts = 0;
    }
    if (VoiceRecognizer.restartAttempts > VoiceRecognizer.MAX_RESTART_ATTEMPTS) {
      VoiceRecognizer.failSession('语音识别连续中断，请点击停止后重试或直接输入文字');
      return;
    }
    VoiceRecognizer.scheduleRestart(60);
  }

  private static onEngineError(errorCode: number, errorMessage: string): void {
    if (!VoiceRecognizer.running) {
      return;
    }
    console.warn(`[VoiceRecognizer] onError ${errorCode} ${errorMessage}`);
    if (VoiceRecognizer.stopping) {
      VoiceRecognizer.handleCompleteAfterStop();
      return;
    }
    if (VoiceRecognizer.isFatalError(errorCode)) {
      VoiceRecognizer.failSession(VoiceRecognizer.errorMessage(errorCode));
      return;
    }
    VoiceRecognizer.restartAttempts += 1;
    if (VoiceRecognizer.restartAttempts > VoiceRecognizer.MAX_RESTART_ATTEMPTS) {
      VoiceRecognizer.failSession(VoiceRecognizer.errorMessage(errorCode));
      return;
    }
    // 可恢复异常（如识别异常 / 会话超限 / 引擎未就绪）：自动重建会话继续拾取，不让停顿或瞬时异常结束拾取
    VoiceRecognizer.scheduleRestart(160 * VoiceRecognizer.restartAttempts);
  }

  private static scheduleRestart(delayMs: number): void {
    if (!VoiceRecognizer.running || VoiceRecognizer.stopping || VoiceRecognizer.restarting) {
      return;
    }
    VoiceRecognizer.restarting = true;
    const oldEngine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    VoiceRecognizer.engine = null;
    if (oldEngine !== null) {
      VoiceRecognizer.shutdownEngineQuietly(oldEngine);
    }
    VoiceRecognizer.sessionId = VoiceRecognizer.newSessionId();
    if (VoiceRecognizer.restartTimer >= 0) {
      clearTimeout(VoiceRecognizer.restartTimer);
    }
    VoiceRecognizer.restartTimer = setTimeout((): void => {
      VoiceRecognizer.restartTimer = -1;
      VoiceRecognizer.runRestart();
    }, delayMs);
  }

  private static async runRestart(): Promise<void> {
    if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
      VoiceRecognizer.restarting = false;
      return;
    }
    const gen: number = VoiceRecognizer.generation;
    try {
      const engine: speechRecognizer.SpeechRecognitionEngine = await VoiceRecognizer.createEngine();
      if (gen !== VoiceRecognizer.generation) {
        VoiceRecognizer.shutdownEngineQuietly(engine);
        return;
      }
      if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
        VoiceRecognizer.shutdownEngineQuietly(engine);
        VoiceRecognizer.restarting = false;
        return;
      }
      VoiceRecognizer.engine = engine;
      VoiceRecognizer.sessionStartedAt = Date.now();
      VoiceRecognizer.startListeningOnEngine(engine);
      VoiceRecognizer.restarting = false;
      // 补写会话重建期间缓存的音频，避免停顿后开头丢字
      VoiceRecognizer.writePending();
      console.info(`[VoiceRecognizer] session restarted: ${VoiceRecognizer.sessionId}`);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[VoiceRecognizer] restart failed: ${err.code} ${err.message}`);
      VoiceRecognizer.restarting = false;
      if (gen !== VoiceRecognizer.generation) {
        return;
      }
      if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
        return;
      }
      VoiceRecognizer.restartAttempts += 1;
      if (VoiceRecognizer.restartAttempts > VoiceRecognizer.MAX_RESTART_ATTEMPTS) {
        VoiceRecognizer.failSession('语音识别中断，请点击停止后重试或直接输入文字');
        return;
      }
      VoiceRecognizer.restarting = true;
      VoiceRecognizer.restartTimer = setTimeout((): void => {
        VoiceRecognizer.restartTimer = -1;
        VoiceRecognizer.runRestart();
      }, 180 * VoiceRecognizer.restartAttempts);
    }
  }

  private static isFatalError(errorCode: number): boolean {
    // 401 参数错误 / 1002200001 创建引擎失败 / 1002200012 无麦克风权限
    return errorCode === 401 || errorCode === 1002200001 || errorCode === 1002200012;
  }

  private static errorMessage(errorCode: number): string {
    if (errorCode === 1002200006) {
      return '语音识别引擎正忙，请稍后再试';
    }
    if (errorCode === 1002200001) {
      return '当前设备暂时无法初始化离线语音识别，请直接输入文字';
    }
    if (errorCode === 1002200012) {
      return '没有麦克风权限，请在系统设置中允许“慧英语”使用麦克风';
    }
    return '语音识别失败，请重试或直接输入文字';
  }

  // ------------------------------------------------------------ 停止与清理

  private static finishCapture(): void {
    const cap: audio.AudioCapturer | null = VoiceRecognizer.capturer;
    if (cap !== null) {
      try {
        cap.off('readData');
      } catch (e) {
        console.warn(`[VoiceRecognizer] off readData failed: ${JSON.stringify(e)}`);
      }
      try {
        cap.stop();
      } catch (e) {
        console.warn(`[VoiceRecognizer] stop capturer failed: ${JSON.stringify(e)}`);
      }
    }
    VoiceRecognizer.pending = new Uint8Array(0);
    const engine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    if (engine === null) {
      VoiceRecognizer.handleCompleteAfterStop();
      return;
    }
    if (VoiceRecognizer.stopTimer >= 0) {
      clearTimeout(VoiceRecognizer.stopTimer);
      VoiceRecognizer.stopTimer = -1;
    }
    try {
      engine.finish(VoiceRecognizer.sessionId);
    } catch (e) {
      console.warn(`[VoiceRecognizer] engine finish failed: ${JSON.stringify(e)}`);
      VoiceRecognizer.handleCompleteAfterStop();
      return;
    }
    if (!VoiceRecognizer.running) {
      // finish 同步触发了 onComplete，已收尾
      return;
    }
    // 兜底：个别机型 finish 后不回调 onComplete
    VoiceRecognizer.stopTimer = setTimeout((): void => {
      VoiceRecognizer.stopTimer = -1;
      VoiceRecognizer.handleCompleteAfterStop();
    }, VoiceRecognizer.STOP_FALLBACK_MS);
  }

  private static abortPendingStart(): void {
    VoiceRecognizer.creating = false;
    VoiceRecognizer.running = false;
    const listener: VoiceRecognizerListener | null = VoiceRecognizer.listener;
    VoiceRecognizer.listener = null;
    VoiceRecognizer.cleanup();
    if (listener !== null) {
      listener.onError('已停止语音拾取');
    }
  }

  private static handleCompleteAfterStop(): void {
    const listener: VoiceRecognizerListener | null = VoiceRecognizer.listener;
    if (listener === null) {
      VoiceRecognizer.cleanup();
      return;
    }
    VoiceRecognizer.listener = null;
    const finalText: string = VoiceRecognizer.finalized.trim();
    VoiceRecognizer.cleanup();
    if (finalText.length > 0) {
      listener.onFinal(finalText);
    } else {
      listener.onError('没有识别到语音内容，请靠近麦克风重试，或直接输入文字');
    }
  }

  private static failSession(message: string): void {
    const listener: VoiceRecognizerListener | null = VoiceRecognizer.listener;
    VoiceRecognizer.listener = null;
    const finalText: string = VoiceRecognizer.finalized.trim();
    VoiceRecognizer.cleanup();
    if (listener === null) {
      return;
    }
    if (finalText.length > 0) {
      // 已识别的文本不丢弃，先交付文本再提示中断原因
      listener.onFinal(finalText);
      if (listener.onNotice !== undefined) {
        try {
          listener.onNotice(message);
        } catch (e) {
          console.warn(`[VoiceRecognizer] onNotice callback failed: ${JSON.stringify(e)}`);
        }
      }
    } else {
      listener.onError(message);
    }
  }

  private static notifyPartial(text: string): void {
    const listener: VoiceRecognizerListener | null = VoiceRecognizer.listener;
    if (listener !== null) {
      try {
        listener.onPartial(text);
      } catch (e) {
        console.warn(`[VoiceRecognizer] onPartial callback failed: ${JSON.stringify(e)}`);
      }
    }
  }

  private static notifyNotice(message: string): void {
    const listener: VoiceRecognizerListener | null = VoiceRecognizer.listener;
    if (listener !== null && listener.onNotice !== undefined) {
      try {
        listener.onNotice(message);
      } catch (e) {
        console.warn(`[VoiceRecognizer] onNotice callback failed: ${JSON.stringify(e)}`);
      }
    }
  }

  private static mergeText(base: string, incoming: string): string {
    if (incoming.length === 0) {
      return base;
    }
    if (base.length === 0) {
      return incoming;
    }
    if (incoming === base) {
      return base;
    }
    // 部分结果重复当前句：保留已累积的完整文本
    if (base.endsWith(incoming)) {
      return base;
    }
    // 引擎返回的是累积全文（包含前文）：用新全文替换
    if (incoming.startsWith(base)) {
      return incoming;
    }
    // 引擎按句追加：直接拼接已累积文本与新句子
    return base + incoming;
  }

  private static startTicker(): void {
    VoiceRecognizer.stopTicker();
    VoiceRecognizer.tickTimer = setInterval((): void => {
      if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
        return;
      }
      VoiceRecognizer.refreshNotificationIfNeeded();
    }, VoiceRecognizer.TICK_MS);
  }

  private static stopTicker(): void {
    if (VoiceRecognizer.tickTimer >= 0) {
      clearInterval(VoiceRecognizer.tickTimer);
      VoiceRecognizer.tickTimer = -1;
    }
  }

  private static refreshNotificationIfNeeded(): void {
    if (!VoiceRecognizer.running || VoiceRecognizer.stopping) {
      return;
    }
    const seconds: number = VoiceRecognizer.activeSeconds();
    if (seconds === VoiceRecognizer.lastNoticeSec) {
      return;
    }
    VoiceRecognizer.lastNoticeSec = seconds;
    try {
      VoiceBackground.updateStatus(seconds);
    } catch (e) {
      console.warn(`[VoiceRecognizer] update status failed: ${JSON.stringify(e)}`);
    }
  }

  private static shutdownEngineQuietly(engine: speechRecognizer.SpeechRecognitionEngine): void {
    try {
      engine.shutdown();
    } catch (e) {
      console.warn(`[VoiceRecognizer] shutdown engine failed: ${JSON.stringify(e)}`);
    }
  }

  private static releaseCapturerQuietly(capturer: audio.AudioCapturer): void {
    try {
      capturer.release();
    } catch (e) {
      console.warn(`[VoiceRecognizer] release capturer failed: ${JSON.stringify(e)}`);
    }
  }

  private static cleanup(): void {
    VoiceRecognizer.generation += 1;
    if (VoiceRecognizer.stopTimer >= 0) {
      clearTimeout(VoiceRecognizer.stopTimer);
      VoiceRecognizer.stopTimer = -1;
    }
    if (VoiceRecognizer.restartTimer >= 0) {
      clearTimeout(VoiceRecognizer.restartTimer);
      VoiceRecognizer.restartTimer = -1;
    }
    VoiceRecognizer.stopTicker();
    const cap: audio.AudioCapturer | null = VoiceRecognizer.capturer;
    VoiceRecognizer.capturer = null;
    if (cap !== null) {
      try {
        cap.off('readData');
      } catch (e) {
        console.warn(`[VoiceRecognizer] off readData cleanup failed: ${JSON.stringify(e)}`);
      }
      try {
        cap.stop();
      } catch (e) {
        console.warn(`[VoiceRecognizer] stop capturer cleanup failed: ${JSON.stringify(e)}`);
      }
      try {
        cap.release();
      } catch (e) {
        console.warn(`[VoiceRecognizer] release capturer failed: ${JSON.stringify(e)}`);
      }
    }
    const engine: speechRecognizer.SpeechRecognitionEngine | null = VoiceRecognizer.engine;
    VoiceRecognizer.engine = null;
    VoiceRecognizer.running = false;
    VoiceRecognizer.stopping = false;
    VoiceRecognizer.restarting = false;
    VoiceRecognizer.creating = false;
    VoiceRecognizer.pending = new Uint8Array(0);
    VoiceRecognizer.sessionId = '';
    VoiceRecognizer.startAt = 0;
    VoiceRecognizer.lastNoticeSec = -1;
    if (engine !== null) {
      VoiceRecognizer.shutdownEngineQuietly(engine);
    }
    // 关闭后台连续任务并移除状态通知（异步执行，不阻塞回调）
    VoiceBackground.stop();
  }
}
