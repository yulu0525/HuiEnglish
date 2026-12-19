import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ApiClient, MeetingDetail } from '../core/http/ApiClient';
import { MeetingRecorder, RecordedMeeting, MEETING_RECORD_MAX_BYTES } from '../core/meeting/MeetingRecorder';
import { MeetingFormats } from '../core/meeting/MeetingFormats';
import { VoiceBackground } from '../core/speech/VoiceBackground';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

/**
 * 会议录音页：录制 16k 单声道 WAV（支持息屏后台持续录音），停止后上传到服务端
 * （服务端存入阿里云 OSS 并异步转写、区分说话人、生成总结），随后跳转会议详情查看与人工标注。
 */
@Entry
@Component
struct MeetingRecordPage {
  @State phase: string = 'idle'; // idle | recording | uploading | pending
  @State elapsedSec: number = 0;
  @State recordedBytes: number = 0;
  @State warning: string = '';
  @State error: string = '';
  @State starting: boolean = false;
  @State confirmDiscard: boolean = false;
  private ctx: common.UIAbilityContext | null = null;
  private ticker: number = -1;
  private pendingRec: RecordedMeeting | null = null;
  private pendingData: ArrayBuffer | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    if (MeetingRecorder.isRunning()) {
      this.phase = 'recording';
      this.elapsedSec = Math.floor(MeetingRecorder.elapsedMs() / 1000);
      this.recordedBytes = MeetingRecorder.bytesWritten();
      this.warning = MeetingRecorder.lastWarning();
      this.startTicker();
    }
  }

  aboutToDisappear(): void {
    this.stopTicker();
  }

  onBackPress(): boolean {
    if (this.phase === 'recording') {
      this.confirmDiscard = true;
      return true;
    }
    return false;
  }

  private startTicker(): void {
    this.stopTicker();
    this.ticker = setInterval(() => {
      if (MeetingRecorder.isRunning()) {
        this.elapsedSec = Math.floor(MeetingRecorder.elapsedMs() / 1000);
        this.recordedBytes = MeetingRecorder.bytesWritten();
        VoiceBackground.updateStatus(this.elapsedSec);
        if (MeetingRecorder.isOverflowed()) {
          promptAction.showToast({ message: '已达到单次录音时长上限，自动停止并上传' });
          this.stopAndUpload();
        }
      }
    }, 500);
  }

  private stopTicker(): void {
    if (this.ticker >= 0) {
      clearInterval(this.ticker);
      this.ticker = -1;
    }
  }

  private async startRecording(): Promise<void> {
    if (this.starting || this.phase === 'recording' || this.phase === 'uploading') {
      return;
    }
    if (this.ctx === null) {
      this.error = '页面未就绪，请稍后重试';
      return;
    }
    this.starting = true;
    this.error = '';
    this.warning = '';
    this.elapsedSec = 0;
    this.recordedBytes = 0;
    try {
      await MeetingRecorder.start(this.ctx);
      this.phase = 'recording';
      this.warning = MeetingRecorder.lastWarning();
      this.startTicker();
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '录音启动失败，请稍后重试';
    } finally {
      this.starting = false;
    }
  }

  private async stopAndUpload(): Promise<void> {
    if (this.phase === 'uploading' || this.phase === 'pending') {
      return;
    }
    this.stopTicker();
    this.phase = 'uploading';
    this.error = '';
    let rec: RecordedMeeting | null = null;
    try {
      rec = await MeetingRecorder.stop();
      this.pendingRec = rec;
      this.recordedBytes = rec.size;
      this.elapsedSec = Math.floor(rec.durationMs / 1000);
      const data: ArrayBuffer = await MeetingRecorder.readRecordedFile(rec.path);
      this.pendingData = data;
      await this.uploadRecording(rec, data);
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '录音停止或上传失败，请稍后重试';
      if (this.pendingRec !== null && this.pendingData !== null) {
        this.phase = 'pending';
      } else {
        this.phase = 'idle';
      }
    }
  }

  private async retryUpload(): Promise<void> {
    if (this.pendingRec === null || this.pendingData === null || this.phase === 'uploading') {
      return;
    }
    this.phase = 'uploading';
    this.error = '';
    try {
      await this.uploadRecording(this.pendingRec, this.pendingData);
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '上传失败，请检查网络后重试';
      this.phase = 'pending';
    }
  }

  private async uploadRecording(rec: RecordedMeeting, data: ArrayBuffer): Promise<void> {
    const today: Date = new Date();
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    const title: string = `会议录音 ${pad(today.getMonth() + 1)}-${pad(today.getDate())} ${pad(today.getHours())}:${pad(today.getMinutes())}`;
    const detail: MeetingDetail = await ApiClient.uploadMeeting(rec.fileName, title, 'record', 0, 'audio/wav', data);
    MeetingRecorder.deleteFileQuietly(rec.path);
    this.pendingRec = null;
    this.pendingData = null;
    promptAction.showToast({ message: '上传成功，正在转写与总结' });
    router.replaceUrl({ url: 'pages/MeetingDetailPage', params: { meetingId: detail.meeting.id } });
  }

  private async discardRecording(): Promise<void> {
    this.stopTicker();
    this.confirmDiscard = false;
    try {
      await MeetingRecorder.discard();
    } catch (e) {
      console.warn(`[MeetingRecordPage] discard failed: ${JSON.stringify(e)}`);
    }
    if (this.pendingRec !== null) {
      MeetingRecorder.deleteFileQuietly(this.pendingRec.path);
      this.pendingRec = null;
      this.pendingData = null;
    }
    this.phase = 'idle';
    this.elapsedSec = 0;
    this.recordedBytes = 0;
    this.warning = '';
    this.error = '';
  }

  private discardPending(): void {
    if (this.pendingRec !== null) {
      MeetingRecorder.deleteFileQuietly(this.pendingRec.path);
    }
    this.pendingRec = null;
    this.pendingData = null;
    this.phase = 'idle';
    this.error = '';
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(16)
            .fontColor(C_PRIMARY)
            .onClick(() => {
              if (this.phase === 'recording') {
                this.confirmDiscard = true;
              } else {
                router.back();
              }
            })
          Text('录制会议')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          Text('人员库')
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .padding({ left: 10, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              router.pushUrl({ url: 'pages/MeetingPersonsPage' });
            })
        }
        .width('100%')
        .padding({ top: 10 })

        if (!ApiClient.isLoggedIn()) {
          this.TipCard('请先登录', '会议录音上传与转写总结需要登录账号。请返回 AI 工作台登录后再来录制。')
        } else if (this.phase === 'recording') {
          this.RecordingCard()
        } else if (this.phase === 'uploading') {
          Column({ space: 10 }) {
            Text('正在上传会议音频并提交转写…')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text(`已录制 ${MeetingFormats.formatMs(this.elapsedSec * 1000)} · ${MeetingFormats.fileSizeLabel(this.recordedBytes)}；大文件上传需要一些时间，请保持应用在前台。`)
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
            LoadingProgress()
              .width(36)
              .height(36)
              .color(C_PRIMARY)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })
        } else if (this.phase === 'pending') {
          Column({ space: 10 }) {
            Text('录音已保存，但上传未成功')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            if (this.error.length > 0) {
              Text(this.error)
                .fontSize(12)
                .fontColor(C_DANGER)
                .lineHeight(18)
            }
            Text(`音频时长 ${MeetingFormats.formatMs(this.elapsedSec * 1000)}，可重试上传或放弃本次录音。`)
              .fontSize(12)
              .fontColor(C_SUB)
            Row({ space: 8 }) {
              Button('重新上传')
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .fontColor('#FFFFFF')
                .backgroundColor(C_PRIMARY)
                .borderRadius(12)
                .onClick(() => {
                  this.retryUpload();
                })
              Button('放弃录音')
                .height(40)
                .fontSize(13)
                .fontColor(C_DANGER)
                .backgroundColor(C_DANGER_SOFT)
                .borderRadius(12)
                .onClick(() => {
                  this.discardPending();
                })
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })
        } else {
          // idle
          Column({ space: 10 }) {
            Text('录制会议音频')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text('以 16kHz 单声道 WAV 录制；息屏或切到后台后会继续录音（需允许通知与后台运行）。停止后自动上传到云端并开始转写、区分说话人与生成总结。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(19)
            Text('单次最长约 100 分钟（文件不超过 200MB）；录制中可随时回到本页停止并上传。')
              .fontSize(12)
              .fontColor(C_HINT)
              .lineHeight(19)
            if (this.error.length > 0) {
              Text(this.error)
                .fontSize(12)
                .fontColor(C_DANGER)
                .lineHeight(18)
            }
            Button(this.starting ? '正在启动麦克风…' : '开始录音')
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .backgroundColor(this.starting ? '#C9D3CF' : C_PRIMARY)
              .borderRadius(14)
              .enabled(!this.starting)
              .onClick(() => {
                this.startRecording();
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })

          this.GuideCard()
        }

        if (this.confirmDiscard) {
          Row({ space: 8 }) {
            Text('放弃本次录音？已录制的音频将被删除')
              .fontSize(12)
              .fontColor(C_DANGER)
              .layoutWeight(1)
            Button('继续录音')
              .height(34)
              .fontSize(12)
              .fontColor(C_SUB)
              .backgroundColor('#F1ECE1')
              .borderRadius(10)
              .onClick(() => {
                this.confirmDiscard = false;
              })
            Button('放弃')
              .height(34)
              .fontSize(12)
              .fontColor('#FFFFFF')
              .backgroundColor(C_DANGER)
              .borderRadius(10)
              .onClick(() => {
                this.discardRecording();
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(C_DANGER_SOFT)
          .borderRadius(12)
        }
        Text('')
          .height(14)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }

  @Builder
  RecordingCard() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Circle({ width: 10, height: 10 })
          .fill(C_DANGER)
        Text('正在录制会议')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_DANGER)
        Blank()
        Text(`${MeetingFormats.fileSizeLabel(this.recordedBytes)} / ${MeetingFormats.fileSizeLabel(MEETING_RECORD_MAX_BYTES)}`)
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')

      Text(MeetingFormats.formatMs(this.elapsedSec * 1000))
        .fontSize(44)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
        .textAlign(TextAlign.Center)

      if (this.warning.length > 0) {
        Text(this.warning)
          .fontSize(12)
          .fontColor(C_AMBER)
          .lineHeight(18)
          .width('100%')
          .padding(10)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(10)
      }
      Text('提示：录音为 16k 单声道 WAV，后台与息屏会继续录制；停止后自动上传并开始转写、区分说话人、生成总结，你可以在详情页为说话人指定姓名、别名和备注并保存声学特征。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
        .width('100%')

      Button('停止并上传')
        .width('100%')
        .height(46)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .backgroundColor(C_PRIMARY)
        .borderRadius(14)
        .onClick(() => {
          this.stopAndUpload();
        })
      Button('放弃录音')
        .width('100%')
        .height(40)
        .fontSize(13)
        .fontColor(C_DANGER)
        .backgroundColor(C_DANGER_SOFT)
        .borderRadius(12)
        .onClick(() => {
          this.confirmDiscard = true;
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  GuideCard() {
    Column({ space: 8 }) {
      Text('录音转写后可以做什么')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
      Text('1. 自动生成带时间戳的发言原文，并按不同说话人分开整理。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
      Text('2. 识别说话人不仅靠音色：待确认结果会给候选姓名与相似度，你可逐个确认、改选或忽略。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
      Text('3. 手动为说话人指定姓名、别名、备注后，系统保存其声学特征；后续会议自动匹配，也可随时移动片段、校正原文和合并说话人。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
      Text('4. 生成归纳总结（摘要、要点、决定、待办、各人观点、未决问题与风险），并可导出 Markdown / Word / Excel。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_PRIMARY_SOFT)
    .borderRadius(16)
  }

  @Builder
  TipCard(title: string, desc: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
      Text(desc)
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(19)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_AMBER_SOFT)
    .borderRadius(16)
  }
}
