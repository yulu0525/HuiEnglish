import { audio } from '@kit.AudioKit';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { VoiceRecognizer } from '../speech/VoiceRecognizer';
import { VoiceBackground } from '../speech/VoiceBackground';

/** 一次会议录音的结果（WAV 文件路径与时长） */
export interface RecordedMeeting {
  path: string;
  fileName: string;
  size: number;
  durationMs: number;
}

/** 录音上限约 190MB（16k 单声道 16bit 约 100 分钟），避免超过服务端 200MB 上传限制 */
export const MEETING_RECORD_MAX_BYTES: number = 190 * 1024 * 1024;

/**
 * 会议录音器：AudioCapturer 采集 16k 单声道 S16LE PCM，流式写入应用沙箱 WAV 文件（不在内存中堆积整段音频）。
 * - 通过 VoiceBackground 申请 AUDIO_RECORDING 连续任务与常驻通知，息屏 / 切后台后继续录音；
 * - 停止时在文件头部补写标准 WAV 头（RIFF/WAVE/fmt /data），可直接上传服务端存入 OSS 并转写。
 */
export class MeetingRecorder {
  private static capturer: audio.AudioCapturer | null = null;
  private static fd: number = -1;
  private static filePath: string = '';
  private static fileName: string = '';
  private static startedAt: number = 0;
  private static totalBytes: number = 0;
  private static running: boolean = false;
  private static creating: boolean = false;
  private static stopping: boolean = false;
  private static overflowed: boolean = false;
  private static warning: string = '';

  static isRunning(): boolean {
    return MeetingRecorder.running;
  }

  static isCreating(): boolean {
    return MeetingRecorder.creating;
  }

  static elapsedMs(): number {
    if (MeetingRecorder.startedAt <= 0) {
      return 0;
    }
    const diff: number = Date.now() - MeetingRecorder.startedAt;
    return diff > 0 ? diff : 0;
  }

  static bytesWritten(): number {
    return MeetingRecorder.totalBytes;
  }

  static isOverflowed(): boolean {
    return MeetingRecorder.overflowed;
  }

  /** 最近一次 start 返回的降级提示（后台录音 / 通知不可用的原因） */
  static lastWarning(): string {
    return MeetingRecorder.warning;
  }

  /** 开始录音：校验麦克风权限 → 创建 WAV 文件 → 启动采集 → 申请后台连续任务 */
  static async start(ctx: common.UIAbilityContext): Promise<void> {
    if (MeetingRecorder.running || MeetingRecorder.creating) {
      return;
    }
    const granted: boolean = await VoiceRecognizer.ensureMicrophonePermission(ctx);
    if (!granted) {
      throw new Error('未获得麦克风权限，请在系统设置中允许「慧英语」使用麦克风');
    }
    MeetingRecorder.creating = true;
    MeetingRecorder.stopping = false;
    MeetingRecorder.warning = '';
    MeetingRecorder.overflowed = false;
    MeetingRecorder.totalBytes = 0;
    MeetingRecorder.startedAt = 0;
    const stamp: number = Date.now();
    MeetingRecorder.fileName = `meeting_${stamp}.wav`;
    MeetingRecorder.filePath = `${ctx.filesDir}/${MeetingRecorder.fileName}`;
    try {
      const file: fileIo.File = fileIo.openSync(MeetingRecorder.filePath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      MeetingRecorder.fd = file.fd;
      // 预占 44 字节 WAV 头，停止时按实际数据长度回填
      fileIo.writeSync(MeetingRecorder.fd, new ArrayBuffer(44));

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
      if (MeetingRecorder.stopping) {
        MeetingRecorder.releaseQuietly(capturer);
        MeetingRecorder.cleanupFile();
        return;
      }
      MeetingRecorder.capturer = capturer;
      capturer.on('readData', (buffer: ArrayBuffer): void => {
        MeetingRecorder.onAudio(buffer);
      });
      MeetingRecorder.running = true;
      MeetingRecorder.creating = false;
      MeetingRecorder.startedAt = Date.now();
      await capturer.start();
      if (MeetingRecorder.stopping) {
        return;
      }
      // 采集真正开始后再申请后台连续任务与常驻通知，失败仅降级提示，不影响前台录音
      try {
        MeetingRecorder.warning = await VoiceBackground.start(ctx);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        console.warn(`[MeetingRecorder] background start failed: ${err.code} ${err.message}`);
        MeetingRecorder.warning = '未能开启后台持续录音，息屏或切到后台后录音可能中断';
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.error(`[MeetingRecorder] start failed: ${err.code} ${err.message}`);
      MeetingRecorder.creating = false;
      MeetingRecorder.running = false;
      MeetingRecorder.startedAt = 0;
      const cap: audio.AudioCapturer | null = MeetingRecorder.capturer;
      MeetingRecorder.capturer = null;
      if (cap !== null) {
        MeetingRecorder.releaseQuietly(cap);
      }
      MeetingRecorder.cleanupFile();
      if (err.message !== undefined && err.message.length > 0) {
        throw new Error(`录音启动失败：${err.message}`);
      }
      throw new Error('录音启动失败，请检查麦克风权限或稍后重试');
    }
  }

  /** 停止录音：结束采集与后台任务，回填 WAV 头并关闭文件 */
  static async stop(): Promise<RecordedMeeting> {
    if (!MeetingRecorder.running && !MeetingRecorder.creating) {
      throw new Error('当前没有正在进行的会议录音');
    }
    MeetingRecorder.stopping = true;
    const cap: audio.AudioCapturer | null = MeetingRecorder.capturer;
    MeetingRecorder.capturer = null;
    if (cap !== null) {
      try {
        cap.off('readData');
      } catch (e) {
        console.warn(`[MeetingRecorder] off readData failed: ${JSON.stringify(e)}`);
      }
      try {
        await cap.stop();
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        console.warn(`[MeetingRecorder] capturer stop failed: ${err.code} ${err.message}`);
      }
      MeetingRecorder.releaseQuietly(cap);
    }
    VoiceBackground.stop();
    const dataBytes: number = MeetingRecorder.totalBytes;
    const durationMs: number = Math.round(dataBytes / 32);
    const path: string = MeetingRecorder.filePath;
    const fileName: string = MeetingRecorder.fileName;
    MeetingRecorder.finalizeWav(dataBytes);
    MeetingRecorder.running = false;
    MeetingRecorder.creating = false;
    MeetingRecorder.stopping = false;
    MeetingRecorder.startedAt = 0;
    if (dataBytes <= 0) {
      MeetingRecorder.deleteFileQuietly(path);
      throw new Error('录音时间过短，未采集到音频数据');
    }
    return { path: path, fileName: fileName, size: dataBytes + 44, durationMs: durationMs };
  }

  /** 放弃当前录音并删除临时 WAV 文件 */
  static async discard(): Promise<void> {
    const path: string = MeetingRecorder.filePath;
    if (MeetingRecorder.running || MeetingRecorder.creating) {
      try {
        const cap: audio.AudioCapturer | null = MeetingRecorder.capturer;
        MeetingRecorder.capturer = null;
        if (cap !== null) {
          try {
            cap.off('readData');
          } catch (e) {
            console.warn(`[MeetingRecorder] off readData failed: ${JSON.stringify(e)}`);
          }
          try {
            await cap.stop();
          } catch (e) {
            console.warn(`[MeetingRecorder] capturer stop failed: ${JSON.stringify(e)}`);
          }
          MeetingRecorder.releaseQuietly(cap);
        }
        VoiceBackground.stop();
      } finally {
        MeetingRecorder.running = false;
        MeetingRecorder.creating = false;
        MeetingRecorder.stopping = false;
        MeetingRecorder.startedAt = 0;
        MeetingRecorder.totalBytes = 0;
        MeetingRecorder.closeFdQuietly();
      }
    }
    MeetingRecorder.deleteFileQuietly(path);
    MeetingRecorder.filePath = '';
    MeetingRecorder.fileName = '';
  }

  /** 读取录音文件全部字节（用于上传） */
  static async readRecordedFile(path: string): Promise<ArrayBuffer> {
    const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(file.fd);
      const size: number = stat.size;
      if (size <= 0) {
        throw new Error('录音文件为空');
      }
      const target = new Uint8Array(size);
      let total: number = 0;
      while (total < size) {
        const chunk: ArrayBuffer = new ArrayBuffer(size - total);
        const read: number = fileIo.readSync(file.fd, chunk, { length: size - total });
        if (read <= 0) {
          break;
        }
        target.set(new Uint8Array(chunk, 0, read), total);
        total += read;
      }
      const result = target.slice(0, total);
      return result.buffer as ArrayBuffer;
    } finally {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        console.warn(`[MeetingRecorder] close read file failed: ${JSON.stringify(e)}`);
      }
    }
  }

  static deleteFileQuietly(path: string): void {
    if (path.length === 0) {
      return;
    }
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (e) {
      console.warn(`[MeetingRecorder] unlink failed: ${JSON.stringify(e)}`);
    }
  }

  private static onAudio(buffer: ArrayBuffer): void {
    if (!MeetingRecorder.running || MeetingRecorder.fd < 0) {
      return;
    }
    try {
      const written: number = fileIo.writeSync(MeetingRecorder.fd, buffer);
      MeetingRecorder.totalBytes += written > 0 ? written : buffer.byteLength;
      if (MeetingRecorder.totalBytes >= MEETING_RECORD_MAX_BYTES) {
        MeetingRecorder.overflowed = true;
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[MeetingRecorder] write pcm failed: ${err.code} ${err.message}`);
    }
  }

  private static finalizeWav(dataBytes: number): void {
    const fd: number = MeetingRecorder.fd;
    MeetingRecorder.fd = -1;
    if (fd >= 0) {
      try {
        fileIo.closeSync(fd);
      } catch (e) {
        console.warn(`[MeetingRecorder] close fd failed: ${JSON.stringify(e)}`);
      }
    }
    // 重新打开文件使写入位置回到开头，回填 44 字节 WAV 头
    // （writeSync 的 WriteOptions.offset 是相对当前文件指针的偏移，不能用它回到文件头）
    const path: string = MeetingRecorder.filePath;
    if (path.length === 0) {
      return;
    }
    let headerFd: number = -1;
    try {
      const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE);
      headerFd = file.fd;
      const header: ArrayBuffer = MeetingRecorder.buildWavHeader(dataBytes);
      fileIo.writeSync(headerFd, header, { length: 44 });
      try {
        fileIo.fsyncSync(headerFd);
      } catch (e) {
        console.warn(`[MeetingRecorder] fsync failed: ${JSON.stringify(e)}`);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[MeetingRecorder] write wav header failed: ${err.code} ${err.message}`);
    } finally {
      if (headerFd >= 0) {
        try {
          fileIo.closeSync(headerFd);
        } catch (e) {
          console.warn(`[MeetingRecorder] close header fd failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  private static buildWavHeader(dataBytes: number): ArrayBuffer {
    const buffer: ArrayBuffer = new ArrayBuffer(44);
    const view: DataView = new DataView(buffer);
    MeetingRecorder.writeAscii(view, 0, 'RIFF');
    view.setUint32(4, 36 + dataBytes, true);
    MeetingRecorder.writeAscii(view, 8, 'WAVE');
    MeetingRecorder.writeAscii(view, 12, 'fmt ');
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, 16000, true);
    view.setUint32(28, 32000, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    MeetingRecorder.writeAscii(view, 36, 'data');
    view.setUint32(40, dataBytes, true);
    return buffer;
  }

  private static writeAscii(view: DataView, offset: number, text: string): void {
    for (let i = 0; i < text.length; i++) {
      view.setUint8(offset + i, text.charCodeAt(i));
    }
  }

  private static cleanupFile(): void {
    MeetingRecorder.closeFdQuietly();
    MeetingRecorder.deleteFileQuietly(MeetingRecorder.filePath);
    MeetingRecorder.filePath = '';
    MeetingRecorder.fileName = '';
    MeetingRecorder.totalBytes = 0;
    MeetingRecorder.startedAt = 0;
  }

  private static closeFdQuietly(): void {
    const fd: number = MeetingRecorder.fd;
    MeetingRecorder.fd = -1;
    if (fd >= 0) {
      try {
        fileIo.closeSync(fd);
      } catch (e) {
        console.warn(`[MeetingRecorder] close fd failed: ${JSON.stringify(e)}`);
      }
    }
  }

  private static releaseQuietly(capturer: audio.AudioCapturer): void {
    try {
      capturer.release();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      console.warn(`[MeetingRecorder] release capturer failed: ${err.code} ${err.message}`);
    }
  }
}
