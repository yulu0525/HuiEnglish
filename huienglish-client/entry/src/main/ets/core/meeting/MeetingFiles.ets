import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface PickedAudio {
  fileName: string;
  size: number;
  contentType: string;
  data: ArrayBuffer;
}

const MAX_AUDIO_BYTES: number = 200 * 1024 * 1024;
const MAX_AUDIO_LABEL: string = '200MB';

/** 会议音频文件选择：读取用户选择的音频文件为二进制字节，供上传到服务端（最终存入阿里云 OSS） */
export class MeetingFiles {
  static async pickAudio(ctx: common.UIAbilityContext): Promise<PickedAudio | null> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const options: picker.DocumentSelectOptions = {
      maxSelectNumber: 1,
      fileSuffixFilters: ['音频|.wav,.mp3,.m4a,.aac,.flac,.ogg,.amr,.pcm']
    };
    const uris: Array<string> = await documentPicker.select(options);
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];
    const fileName: string = MeetingFiles.fileNameFromUri(uri);
    const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(file.fd);
      const size: number = stat.size;
      if (size <= 0) {
        throw new Error('音频文件内容为空');
      }
      if (size > MAX_AUDIO_BYTES) {
        throw new Error(`音频文件不能超过 ${MAX_AUDIO_LABEL}，请压缩或裁剪后再上传`);
      }
      const target = new Uint8Array(size);
      let total: number = 0;
      while (total < size) {
        const chunk: ArrayBuffer = new ArrayBuffer(size - total);
        let read: number = 0;
        try {
          read = fileIo.readSync(file.fd, chunk, { length: size - total });
        } catch (e) {
          const err: BusinessError = e as BusinessError;
          throw new Error(`读取音频文件失败（${err.code}）`);
        }
        if (read <= 0) {
          break;
        }
        target.set(new Uint8Array(chunk, 0, read), total);
        total += read;
      }
      const data = target.slice(0, total);
      return {
        fileName: fileName,
        size: total,
        contentType: MeetingFiles.contentTypeFromName(fileName),
        data: data.buffer as ArrayBuffer
      };
    } finally {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        console.warn(`[MeetingFiles] close file failed: ${JSON.stringify(e)}`);
      }
    }
  }

  static contentTypeFromName(fileName: string): string {
    const lower: string = fileName.toLowerCase();
    if (lower.endsWith('.wav')) {
      return 'audio/wav';
    }
    if (lower.endsWith('.mp3')) {
      return 'audio/mpeg';
    }
    if (lower.endsWith('.m4a') || lower.endsWith('.mp4')) {
      return 'audio/mp4';
    }
    if (lower.endsWith('.aac')) {
      return 'audio/aac';
    }
    if (lower.endsWith('.flac')) {
      return 'audio/flac';
    }
    if (lower.endsWith('.ogg')) {
      return 'audio/ogg';
    }
    if (lower.endsWith('.amr')) {
      return 'audio/amr';
    }
    if (lower.endsWith('.pcm')) {
      return 'audio/pcm';
    }
    return 'application/octet-stream';
  }

  static baseName(fileName: string): string {
    const dot: number = fileName.lastIndexOf('.');
    if (dot > 0) {
      return fileName.substring(0, dot);
    }
    return fileName;
  }

  private static fileNameFromUri(uri: string): string {
    let path: string = uri;
    const query: number = path.indexOf('?');
    if (query >= 0) {
      path = path.substring(0, query);
    }
    const slash: number = path.lastIndexOf('/');
    let name: string = slash >= 0 ? path.substring(slash + 1) : path;
    try {
      name = decodeURIComponent(name);
    } catch (e) {
      console.warn(`[MeetingFiles] decode file name failed: ${JSON.stringify(e)}`);
    }
    return name.length > 0 ? name : '会议音频';
  }
}
