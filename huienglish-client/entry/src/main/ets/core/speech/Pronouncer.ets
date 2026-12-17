import { textToSpeech } from '@kit.CoreSpeechKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * Core Speech Kit 朗读回调：把系统返回的状态写进 hilog，便于排查无声问题。
 */
class PronouncerListener implements textToSpeech.SpeakListener {
  onStart(requestId: string, response: textToSpeech.StartResponse): void {
    console.info(`[Pronouncer] onStart ${requestId}`);
  }

  onComplete(requestId: string, response: textToSpeech.CompleteResponse): void {
    console.info(`[Pronouncer] onComplete ${requestId}`);
  }

  onStop(requestId: string, response: textToSpeech.StopResponse): void {
    console.info(`[Pronouncer] onStop ${requestId}`);
  }

  onError(requestId: string, errorCode: number, errorMessage: string): void {
    console.error(`[Pronouncer] onError ${requestId} code=${errorCode} msg=${errorMessage}`);
  }
}

/**
 * 发音管线（客户端）：
 * P0 真人录音包（预留 audioUrl） → P1 本地缓存 → P2 云端 TTS / NLS → P3 系统 TTS 兜底。
 * 当前落地 P3：Core Speech Kit 离线英文 TTS。
 *
 * 关键点：
 * - 英文必须用 person=8（Laura，美音）；person=0 仅支持中文，会导致 createEngine 直接失败。
 * - 英文音色首次使用需下载语音包（listVoices 查状态，downloadVoice 下载）。
 * - 引擎未就绪时先记下待读文本，初始化完成后自动补播，避免启动早期点击无声。
 */
export class Pronouncer {
  private static engine: textToSpeech.TextToSpeechEngine | null = null;
  private static initPromise: Promise<void> | null = null;
  private static pendingText: string | null = null;
  private static readonly EN_LANGUAGE: string = 'en-US';
  private static readonly EN_PERSON: number = 8;

  static init(ctx: common.Context): void {
    Pronouncer.ensureInitialized();
  }

  private static ensureInitialized(): void {
    if (Pronouncer.engine !== null || Pronouncer.initPromise !== null) {
      return;
    }
    Pronouncer.initPromise = Pronouncer.doInit();
  }

  private static async doInit(): Promise<void> {
    try {
      await Pronouncer.ensureEnglishVoice();
      const initParams: textToSpeech.CreateEngineParams = {
        language: Pronouncer.EN_LANGUAGE,
        person: Pronouncer.EN_PERSON,
        online: 1, // 文档：0 在线(暂不支持)，1 离线(支持)
        extraParams: {
          'style': 'interaction-broadcast',
          'locate': 'CN',
          'name': 'huienglish_tts'
        }
      };
      const engine: textToSpeech.TextToSpeechEngine = await textToSpeech.createEngine(initParams);
      engine.setListener(new PronouncerListener());
      Pronouncer.engine = engine;
      console.info('[Pronouncer] 英文 TTS 引擎就绪');
      const pending: string | null = Pronouncer.pendingText;
      Pronouncer.pendingText = null;
      if (pending !== null) {
        Pronouncer.doSpeak(pending);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.error(`[Pronouncer] 初始化失败 code=${err.code} msg=${err.message}`);
      Pronouncer.engine = null;
      Pronouncer.pendingText = null;
    } finally {
      Pronouncer.initPromise = null;
    }
  }

  /**
   * 确保英文音色已安装；未安装时触发下载。
   */
  private static async ensureEnglishVoice(): Promise<void> {
    try {
      const query: textToSpeech.VoiceQuery = {
        requestId: `voices${Date.now()}`,
        online: 1
      };
      const voices: textToSpeech.VoiceInfo[] = await textToSpeech.listVoices(query);
      let target: textToSpeech.VoiceInfo | null = null;
      for (const v of voices) {
        if (v.person === Pronouncer.EN_PERSON && v.language.indexOf('en') === 0) {
          target = v;
          break;
        }
      }
      if (target === null) {
        console.warn('[Pronouncer] 未查询到英文音色 person=8');
        return;
      }
      console.info(`[Pronouncer] 英文音色状态=${target.status}`);
      if (target.status === 'INSTALLED') {
        return;
      }
      if (target.status === 'EOM') {
        console.warn('[Pronouncer] 英文音色当前不可用(EOM)');
        return;
      }
      await Pronouncer.downloadVoice(target);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[Pronouncer] 查询/下载英文音色失败 code=${err.code} msg=${err.message}`);
    }
  }

  private static downloadVoice(voice: textToSpeech.VoiceInfo): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: BusinessError) => void) => {
      const params: textToSpeech.VoiceDownload = {
        requestId: `dl${Date.now()}`,
        language: voice.language,
        person: voice.person,
        style: voice.style
      };
      let settled: boolean = false;
      const finish = (err?: BusinessError): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        if (err !== undefined) {
          reject(err);
        } else {
          resolve();
        }
      };
      const timer: number = setTimeout(() => {
        console.warn('[Pronouncer] 英文语音包下载超时（60s），先继续尝试创建引擎');
        finish();
      }, 60000);
      textToSpeech.downloadVoice(params, (err: BusinessError, data: textToSpeech.DownloadResponse) => {
        if (err) {
          if (err.code === 1002300010) {
            finish(); // 已下载过
          } else {
            finish(err);
          }
          return;
        }
        data.on('complete', (info: textToSpeech.VoiceInfo) => {
          console.info(`[Pronouncer] 英文语音包下载完成 person=${info.person}`);
          finish();
        });
        data.on('error', (e: BusinessError) => {
          finish(e);
        });
      });
    });
  }

  /** 朗读单词或句子；连续点击会打断上一次朗读 */
  static speak(text: string, accent: string): void {
    const clean: string = text.trim();
    if (clean.length === 0) {
      return;
    }
    if (Pronouncer.engine === null) {
      // 引擎还在初始化/下载语音包：记下最后一次点击，就绪后自动补播
      Pronouncer.pendingText = clean;
      Pronouncer.ensureInitialized();
      return;
    }
    Pronouncer.doSpeak(clean);
  }

  private static doSpeak(text: string): void {
    const engine: textToSpeech.TextToSpeechEngine | null = Pronouncer.engine;
    if (engine === null) {
      return;
    }
    try {
      if (engine.isBusy()) {
        engine.stop();
      }
      // soundChannel 默认值 3 是「语音助手通道」，部分机型该通道音量极低甚至为 0（真机日志 volumeType=9 value=0），
      // 改为 1（媒体流 StreamUsage.MEDIA），跟随手机媒体音量输出。
      // volume 合法范围 [0, 2]，2 为最大增益；queueMode 1 为抢占模式，新点击立即替换旧播报。
      const extraParams: Record<string, Object> = {
        'queueMode': 1,
        'speed': 1.0,
        'volume': 2.0,
        'pitch': 1.0,
        'languageContext': 'en-US',
        'audioType': 'pcm',
        'soundChannel': 1,
        'playType': 1
      };
      const speakParams: textToSpeech.SpeakParams = {
        requestId: `speak${Date.now()}`,
        extraParams: extraParams
      };
      console.info(`[Pronouncer] speak text=${text} req=${speakParams.requestId}`);
      engine.speak(text, speakParams);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.error(`[Pronouncer] speak 失败 code=${err.code} msg=${err.message}`);
    }
  }

  static stop(): void {
    if (Pronouncer.engine === null) {
      return;
    }
    try {
      Pronouncer.engine.stop();
    } catch (e) {
      console.error(`Pronouncer stop failed: ${JSON.stringify(e)}`);
    }
  }

  static shutdown(): void {
    if (Pronouncer.engine === null) {
      return;
    }
    try {
      Pronouncer.engine.shutdown();
    } catch (e) {
      console.error(`Pronouncer shutdown failed: ${JSON.stringify(e)}`);
    }
    Pronouncer.engine = null;
  }
}
