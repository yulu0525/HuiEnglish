import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

export interface PickedDocument {
  fileName: string;
  base64: string;
  size: number;
}

const MAX_PICK_BYTES: number = 5 * 1024 * 1024;
const MAX_PICK_LABEL: string = '5MB';

/** AI 工作台文件工具：选择文件转 base64、导出二进制保存到用户选择的位置 */
export class WorkspaceFiles {
  static async pickDocumentAsBase64(ctx: common.UIAbilityContext): Promise<PickedDocument | null> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const options: picker.DocumentSelectOptions = {
      maxSelectNumber: 1,
      fileSuffixFilters: ['文档|.txt,.md,.markdown,.csv,.json,.docx,.xlsx,.xls,.pptx,.pdf']
    };
    const uris: Array<string> = await documentPicker.select(options);
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];
    const fileName: string = WorkspaceFiles.fileNameFromUri(uri);
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(file.fd);
      const size: number = stat.size;
      if (size <= 0) {
        throw new Error('文件内容为空');
      }
      if (size > MAX_PICK_BYTES) {
        throw new Error(`文件不能超过 ${MAX_PICK_LABEL}，请压缩或拆分后再试`);
      }
      const data: ArrayBuffer = WorkspaceFiles.readAll(file.fd, size);
      const helper: util.Base64Helper = new util.Base64Helper();
      const base64: string = helper.encodeToStringSync(new Uint8Array(data));
      return { fileName: fileName, base64: base64, size: size };
    } finally {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        console.warn(`[WorkspaceFiles] close file failed: ${JSON.stringify(e)}`);
      }
    }
  }

  /** 将导出的二进制内容写入用户通过系统保存面板选择的位置，返回保存 URI */
  static async saveBinary(ctx: common.UIAbilityContext, fileName: string, data: ArrayBuffer): Promise<string> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const options: picker.DocumentSaveOptions = {
      newFileNames: [fileName]
    };
    const uris: Array<string> = await documentPicker.save(options);
    if (uris.length === 0) {
      throw new Error('已取消保存');
    }
    const uri: string = uris[0];
    const file = fileIo.openSync(uri,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, data);
    } finally {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        console.warn(`[WorkspaceFiles] close saved file failed: ${JSON.stringify(e)}`);
      }
    }
    return uri;
  }

  private static readAll(fd: number, size: number): ArrayBuffer {
    const target = new Uint8Array(size);
    let total: number = 0;
    while (total < size) {
      const chunk = new ArrayBuffer(size - total);
      let read: number = 0;
      try {
        read = fileIo.readSync(fd, chunk, { length: size - total });
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        throw new Error(`读取文件失败（${err.code}）`);
      }
      if (read <= 0) {
        break;
      }
      target.set(new Uint8Array(chunk, 0, read), total);
      total += read;
    }
    return Math.min(total, size) === size ? target.buffer as ArrayBuffer : target.slice(0, total).buffer as ArrayBuffer;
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
      console.warn(`[WorkspaceFiles] decode file name failed: ${JSON.stringify(e)}`);
    }
    return name.length > 0 ? name : '未命名文件';
  }

  static safeFileName(title: string, extension: string): string {
    let base: string = title === null || title === undefined ? '' : title.trim();
    if (base.length === 0) {
      base = 'AI工作台';
    }
    base = base.replace(/[\\/:*?"<>|\r\n]+/g, '_').replace(/\s+/g, ' ');
    if (base.length > 36) {
      base = base.substring(0, 36);
    }
    const now: Date = new Date();
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    const stamp: string = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}_${pad(now.getHours())}${pad(now.getMinutes())}`;
    return `${base}_${stamp}.${extension}`;
  }

  static noteTypeLabel(type: string): string {
    if (type === 'daily_task') {
      return '日常事务';
    }
    if (type === 'project_idea') {
      return '项目想法';
    }
    if (type === 'item') {
      return '事项';
    }
    if (type === 'file') {
      return '文件资料';
    }
    return '记录';
  }

  static sourceLabel(source: string): string {
    if (source === 'voice') {
      return '语音转文字';
    }
    if (source === 'file') {
      return '文件导入';
    }
    if (source === 'system') {
      return '系统生成';
    }
    return '文字';
  }

  static joinMeta(first: string, second: string): string {
    const a: string = first === null || first === undefined ? '' : first.trim();
    const b: string = second === null || second === undefined ? '' : second.trim();
    if (a.length > 0 && b.length > 0) {
      return `${a} · ${b}`;
    }
    return a.length > 0 ? a : b;
  }

  static modeLabel(mode: string): string {
    if (mode === 'summary') {
      return '重点摘要';
    }
    if (mode === 'organize') {
      return '内容整理';
    }
    return '深度分析';
  }

  /** 拾取 / 录音时长格式化为 mm:ss（超过 1 小时显示 hh:mm:ss） */
  static durationLabel(seconds: number): string {
    const safe: number = seconds > 0 ? Math.floor(seconds) : 0;
    const hours: number = Math.floor(safe / 3600);
    const minutes: number = Math.floor((safe % 3600) / 60);
    const secs: number = safe % 60;
    const mm: string = minutes < 10 ? `0${minutes}` : `${minutes}`;
    const ss: string = secs < 10 ? `0${secs}` : `${secs}`;
    if (hours > 0) {
      const hh: string = hours < 10 ? `0${hours}` : `${hours}`;
      return `${hh}:${mm}:${ss}`;
    }
    return `${mm}:${ss}`;
  }

  /** 服务端 LocalDateTime 字符串（2026-12-19T08:38:17.123）转为 12-19 08:38 */
  static shortTime(iso: string | null | undefined): string {
    if (iso === null || iso === undefined || iso.length === 0) {
      return '';
    }
    const text: string = iso.replace('T', ' ');
    return text.length >= 16 ? text.substring(5, 16) : text;
  }
}
