/** 会议模块通用文案与格式化：状态、识别结果、特征质量、时长与文件大小 */
export class MeetingFormats {
  static meetingStatusLabel(status: string): string {
    if (status === 'stored') {
      return '已保存，等待处理';
    }
    if (status === 'transcribing') {
      return '正在转写';
    }
    if (status === 'transcribed') {
      return '已转写，总结未完成';
    }
    if (status === 'summarizing') {
      return '正在生成总结';
    }
    if (status === 'completed') {
      return '已完成';
    }
    if (status === 'failed') {
      return '处理失败';
    }
    return status;
  }

  static meetingStatusTone(status: string): string {
    if (status === 'completed') {
      return 'primary';
    }
    if (status === 'failed') {
      return 'danger';
    }
    if (status === 'transcribing' || status === 'summarizing' || status === 'stored') {
      return 'amber';
    }
    return 'sub';
  }

  static summaryStatusLabel(status: string): string {
    if (status === 'generating') {
      return '正在生成总结';
    }
    if (status === 'completed') {
      return '总结已完成';
    }
    if (status === 'failed') {
      return '总结生成失败';
    }
    return '尚未生成总结';
  }

  static recognitionLabel(status: string): string {
    if (status === 'auto') {
      return '自动识别（待核对）';
    }
    if (status === 'pending') {
      return '待确认候选';
    }
    if (status === 'manual') {
      return '人工确认';
    }
    return '未识别';
  }

  static recognitionTone(status: string): string {
    if (status === 'pending') {
      return 'amber';
    }
    if (status === 'auto' || status === 'manual') {
      return 'primary';
    }
    return 'sub';
  }

  static featureLabel(status: string): string {
    if (status === 'ok') {
      return '已提取声学特征';
    }
    if (status === 'low') {
      return '有效语音不足';
    }
    return '未提取特征';
  }

  static sourceLabel(source: string): string {
    if (source === 'record') {
      return '会议录音';
    }
    if (source === 'upload') {
      return '音频上传';
    }
    return '会议音频';
  }

  static exportLabel(format: string): string {
    if (format === 'docx') {
      return 'Word 纪要';
    }
    if (format === 'xlsx') {
      return 'Excel 表格';
    }
    return 'Markdown';
  }

  static formatMs(ms: number): string {
    const safe: number = ms > 0 ? Math.floor(ms) : 0;
    const totalSec: number = Math.floor(safe / 1000);
    const hours: number = Math.floor(totalSec / 3600);
    const minutes: number = Math.floor((totalSec % 3600) / 60);
    const seconds: number = totalSec % 60;
    const mm: string = minutes < 10 ? `0${minutes}` : `${minutes}`;
    const ss: string = seconds < 10 ? `0${seconds}` : `${seconds}`;
    if (hours > 0) {
      const hh: string = hours < 10 ? `0${hours}` : `${hours}`;
      return `${hh}:${mm}:${ss}`;
    }
    return `${mm}:${ss}`;
  }

  static fileSizeLabel(bytes: number): string {
    if (bytes <= 0) {
      return '0 KB';
    }
    if (bytes < 1024 * 1024) {
      return `${Math.max(1, Math.round(bytes / 1024))} KB`;
    }
    const mb: number = bytes / (1024 * 1024);
    return `${mb >= 10 ? Math.round(mb) : Math.round(mb * 10) / 10} MB`;
  }

  static confidencePercent(score: number): string {
    if (score <= 0) {
      return '0%';
    }
    const pct: number = Math.round(score * 100);
    return `${pct > 100 ? 100 : pct}%`;
  }

  /** 服务端 LocalDateTime（2026-12-19T09:48:17.123）转为 12-19 09:48 */
  static shortTime(iso: string | null | undefined): string {
    if (iso === null || iso === undefined || iso.length === 0) {
      return '';
    }
    const text: string = iso.replace('T', ' ');
    return text.length >= 16 ? text.substring(5, 16) : text;
  }
}
