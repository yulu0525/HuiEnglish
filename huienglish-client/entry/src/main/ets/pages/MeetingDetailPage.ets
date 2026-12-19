import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  MeetingActionItem,
  MeetingDetail,
  MeetingExportFile,
  MeetingPerson,
  MeetingSegment,
  MeetingSegmentUpdateRequest,
  MeetingSpeaker,
  MeetingSpeakerAssignRequest,
  MeetingSpeakerGroup,
  MeetingSpeakerViewpoint
} from '../core/http/ApiClient';
import { MeetingFormats } from '../core/meeting/MeetingFormats';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_INPUT: string = '#F7F4EC';
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

interface MeetingDetailParams {
  meetingId?: number;
}

/**
 * 会议详情页：展示转写状态 / 待确认的说话人识别结果 / 归纳总结 / 按说话人整理的带时间戳发言原文；
 * 支持人工标注说话人（确认候选、改选、新建人员、解除关联、合并）、校正片段原文与备注、移动片段、
 * 重命名、重试转写、重新总结、导出 Markdown / Word / Excel 以及删除会议。
 */
@Entry
@Component
struct MeetingDetailPage {
  @State meetingId: number = 0;
  @State detail: MeetingDetail | null = null;
  @State loading: boolean = true;
  @State error: string = '';
  @State busy: string = '';
  @State transcriptMode: string = 'speaker';
  @State showRename: boolean = false;
  @State renameTitle: string = '';
  @State confirmDelete: boolean = false;
  @State exportOpen: boolean = false;

  @State assignSpeakerId: number = 0;
  @State assignPersonId: number = 0;
  @State assignNewName: string = '';
  @State assignAlias: string = '';
  @State assignNotes: string = '';
  @State assignSaving: boolean = false;

  @State mergeFromId: number = 0;

  @State editSegmentId: number = 0;
  @State editText: string = '';
  @State editNote: string = '';
  @State editSpeakerId: number = 0;
  @State segmentSaving: boolean = false;

  private ctx: common.UIAbilityContext | null = null;
  private timer: number = -1;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    const params: MeetingDetailParams | undefined = router.getParams() as MeetingDetailParams | undefined;
    if (params !== undefined && params !== null && params.meetingId !== undefined && params.meetingId !== null) {
      this.meetingId = params.meetingId;
    }
    this.load(true);
  }

  onPageShow(): void {
    if (this.meetingId > 0 && !this.loading) {
      this.load(false);
    }
  }

  aboutToDisappear(): void {
    this.stopPolling();
  }

  private async load(showLoading: boolean): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      this.loading = false;
      this.error = '请先登录后查看会议详情';
      return;
    }
    if (this.meetingId <= 0) {
      this.loading = false;
      this.error = '缺少会议编号';
      return;
    }
    if (showLoading) {
      this.loading = true;
    }
    if (!showLoading) {
      this.error = '';
    }
    try {
      const data: MeetingDetail = await ApiClient.getMeeting(this.meetingId);
      this.detail = data;
      this.error = '';
      this.syncPolling();
    } catch (e) {
      const err: Error = e as Error;
      if (showLoading || this.detail === null) {
        this.error = err.message.length > 0 ? err.message : '加载会议详情失败，请稍后重试';
      }
    } finally {
      this.loading = false;
    }
  }

  private needPolling(): boolean {
    if (this.detail === null) {
      return false;
    }
    const st: string = this.detail.meeting.status;
    return st === 'stored' || st === 'transcribing' || st === 'summarizing'
      || this.detail.meeting.summaryStatus === 'generating';
  }

  private syncPolling(): void {
    if (this.needPolling()) {
      if (this.timer < 0) {
        this.timer = setInterval(() => {
          this.load(false);
        }, 2500);
      }
    } else {
      this.stopPolling();
    }
  }

  private stopPolling(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private errorText(e: Object): string {
    const err: Error = e as Error;
    if (err !== null && err !== undefined && err.message !== undefined && err.message.length > 0) {
      return err.message;
    }
    return '操作失败，请稍后重试';
  }

  // ------------------------------------------------------------ 会议级操作

  private async doRetry(): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'retry';
    try {
      const data: MeetingDetail = await ApiClient.retryMeeting(this.meetingId);
      this.detail = data;
      this.syncPolling();
      this.toast('已重新提交转写与总结');
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  private async doSummarize(): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'summarize';
    try {
      const data: MeetingDetail = await ApiClient.summarizeMeeting(this.meetingId);
      this.detail = data;
      this.syncPolling();
      this.toast('已重新生成会议总结');
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  private openRename(): void {
    if (this.detail === null) {
      return;
    }
    this.renameTitle = this.detail.meeting.title;
    this.showRename = true;
    this.confirmDelete = false;
  }

  private async doRename(): Promise<void> {
    const title: string = this.renameTitle.trim();
    if (title.length === 0) {
      this.toast('请填写会议标题');
      return;
    }
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'rename';
    try {
      const data: MeetingDetail = await ApiClient.renameMeeting(this.meetingId, title);
      this.detail = data;
      this.showRename = false;
      this.toast('会议标题已更新');
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  private async doDelete(): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'delete';
    try {
      await ApiClient.deleteMeeting(this.meetingId);
      this.stopPolling();
      this.toast('会议已删除');
      router.back();
    } catch (e) {
      this.toast(this.errorText(e as Object));
      this.busy = '';
    }
  }

  private async doExport(format: string): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    if (this.ctx === null) {
      this.toast('页面未就绪，请稍后重试');
      return;
    }
    this.busy = 'export-' + format;
    try {
      const file: MeetingExportFile = await ApiClient.exportMeeting(this.meetingId, format);
      const title: string = this.detail !== null ? this.detail.meeting.title : '会议纪要';
      const fileName: string = WorkspaceFiles.safeFileName(title, format);
      await WorkspaceFiles.saveBinary(this.ctx, fileName, file.data);
      this.toast(`已导出：${fileName}`);
      this.exportOpen = false;
    } catch (e) {
      const msg: string = this.errorText(e as Object);
      if (msg !== '已取消保存') {
        this.toast(msg);
      }
    } finally {
      this.busy = '';
    }
  }

  // ------------------------------------------------------------ 说话人标注 / 候选确认 / 合并

  private findSpeaker(id: number): MeetingSpeaker | null {
    if (this.detail === null) {
      return null;
    }
    for (let i = 0; i < this.detail.speakers.length; i++) {
      if (this.detail.speakers[i].id === id) {
        return this.detail.speakers[i];
      }
    }
    return null;
  }

  private openAssign(speaker: MeetingSpeaker): void {
    this.editSegmentId = 0;
    this.mergeFromId = 0;
    if (this.assignSpeakerId === speaker.id) {
      this.assignSpeakerId = 0;
      return;
    }
    this.assignSpeakerId = speaker.id;
    this.assignPersonId = speaker.personId !== null ? speaker.personId : 0;
    this.assignNewName = '';
    this.assignAlias = speaker.personId !== null ? speaker.personAlias : '';
    this.assignNotes = speaker.personId !== null ? speaker.personNotes : '';
    this.assignSaving = false;
  }

  private applyAssignResult(data: MeetingDetail, message: string): void {
    this.detail = data;
    this.assignSpeakerId = 0;
    this.assignPersonId = 0;
    this.assignNewName = '';
    this.assignAlias = '';
    this.assignNotes = '';
    this.mergeFromId = 0;
    this.toast(message);
  }

  private async submitAssign(speaker: MeetingSpeaker): Promise<void> {
    if (this.assignSaving) {
      return;
    }
    const newName: string = this.assignNewName.trim();
    const alias: string = this.assignAlias.trim();
    const notes: string = this.assignNotes.trim();
    let req: MeetingSpeakerAssignRequest;
    if (this.assignPersonId > 0) {
      req = { personId: this.assignPersonId, alias: alias, notes: notes };
    } else if (newName.length > 0) {
      req = { newPersonName: newName, alias: alias, notes: notes };
    } else {
      this.toast('请选择人员库中的人员，或填写新人员姓名');
      return;
    }
    this.assignSaving = true;
    try {
      const data: MeetingDetail = await ApiClient.assignMeetingSpeaker(this.meetingId, speaker.id, req);
      const name: string = this.assignPersonId > 0 ? '已关联人员并保存该说话人的声学特征' : `已新建人员「${newName}」并保存声学特征`;
      this.applyAssignResult(data, name);
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.assignSaving = false;
    }
  }

  private async confirmPending(speaker: MeetingSpeaker): Promise<void> {
    if (speaker.candidatePersonId === null) {
      return;
    }
    const personId: number = speaker.candidatePersonId;
    const name: string = speaker.candidateName;
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'confirm-' + speaker.id;
    try {
      const req: MeetingSpeakerAssignRequest = { personId: personId };
      const data: MeetingDetail = await ApiClient.assignMeetingSpeaker(this.meetingId, speaker.id, req);
      this.detail = data;
      this.toast(`已确认说话人为「${name}」并保存声学特征`);
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  private async rejectCandidate(speaker: MeetingSpeaker): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'reject-' + speaker.id;
    try {
      const req: MeetingSpeakerAssignRequest = { rejectCandidate: true };
      const data: MeetingDetail = await ApiClient.assignMeetingSpeaker(this.meetingId, speaker.id, req);
      this.detail = data;
      if (this.assignSpeakerId === speaker.id) {
        this.assignSpeakerId = 0;
      }
      this.toast('已忽略候选，可继续为说话人指定姓名');
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  private toggleMerge(speakerId: number): void {
    this.editSegmentId = 0;
    this.assignSpeakerId = 0;
    this.mergeFromId = this.mergeFromId === speakerId ? 0 : speakerId;
  }

  private async doMerge(fromId: number, toSpeaker: MeetingSpeaker): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.busy = 'merge-' + fromId;
    try {
      const data: MeetingDetail = await ApiClient.mergeMeetingSpeakers(this.meetingId, fromId, toSpeaker.id);
      this.detail = data;
      this.mergeFromId = 0;
      this.toast(`已合并到「${toSpeaker.displayName}」`);
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.busy = '';
    }
  }

  // ------------------------------------------------------------ 片段编辑

  private openSegment(seg: MeetingSegment): void {
    if (this.editSegmentId === seg.id) {
      this.editSegmentId = 0;
      return;
    }
    this.assignSpeakerId = 0;
    this.mergeFromId = 0;
    this.editSegmentId = seg.id;
    this.editText = seg.text;
    this.editNote = seg.note;
    this.editSpeakerId = seg.speakerId;
    this.segmentSaving = false;
  }

  private closeSegment(): void {
    this.editSegmentId = 0;
    this.segmentSaving = false;
  }

  private async saveSegment(seg: MeetingSegment): Promise<void> {
    if (this.segmentSaving) {
      return;
    }
    const text: string = this.editText.trim();
    if (text.length === 0) {
      this.toast('发言原文不能为空');
      return;
    }
    const req: MeetingSegmentUpdateRequest = { text: text, note: this.editNote.trim() };
    if (this.editSpeakerId > 0 && this.editSpeakerId !== seg.speakerId) {
      req.speakerId = this.editSpeakerId;
    }
    this.segmentSaving = true;
    try {
      const data: MeetingDetail = await ApiClient.updateMeetingSegment(this.meetingId, seg.id, req);
      this.detail = data;
      this.editSegmentId = 0;
      this.toast('发言片段已更新');
    } catch (e) {
      this.toast(this.errorText(e as Object));
    } finally {
      this.segmentSaving = false;
    }
  }

  // ------------------------------------------------------------ 文案辅助

  private statusColor(status: string): string {
    const tone: string = MeetingFormats.meetingStatusTone(status);
    if (tone === 'primary') {
      return C_PRIMARY;
    }
    if (tone === 'danger') {
      return C_DANGER;
    }
    if (tone === 'amber') {
      return C_AMBER;
    }
    return C_SUB;
  }

  private statusBg(status: string): string {
    const tone: string = MeetingFormats.meetingStatusTone(status);
    if (tone === 'primary') {
      return C_PRIMARY_SOFT;
    }
    if (tone === 'danger') {
      return C_DANGER_SOFT;
    }
    if (tone === 'amber') {
      return C_AMBER_SOFT;
    }
    return '#F1ECE1';
  }

  private recognitionColor(status: string): string {
    const tone: string = MeetingFormats.recognitionTone(status);
    if (tone === 'amber') {
      return C_AMBER;
    }
    if (tone === 'primary') {
      return C_PRIMARY;
    }
    return C_SUB;
  }

  private recognitionBg(status: string): string {
    const tone: string = MeetingFormats.recognitionTone(status);
    if (tone === 'amber') {
      return C_AMBER_SOFT;
    }
    if (tone === 'primary') {
      return C_PRIMARY_SOFT;
    }
    return '#F1ECE1';
  }

  private pendingSpeakers(): MeetingSpeaker[] {
    const list: MeetingSpeaker[] = [];
    if (this.detail === null) {
      return list;
    }
    for (let i = 0; i < this.detail.speakers.length; i++) {
      if (this.detail.speakers[i].recognitionStatus === 'pending') {
        list.push(this.detail.speakers[i]);
      }
    }
    return list;
  }

  private mergeTargets(fromId: number): MeetingSpeaker[] {
    const list: MeetingSpeaker[] = [];
    if (this.detail === null) {
      return list;
    }
    for (let i = 0; i < this.detail.speakers.length; i++) {
      if (this.detail.speakers[i].id !== fromId) {
        list.push(this.detail.speakers[i]);
      }
    }
    return list;
  }

  private candidateSummary(speaker: MeetingSpeaker): string {
    if (speaker.candidates.length === 0) {
      return '';
    }
    let text: string = '候选：';
    for (let i = 0; i < speaker.candidates.length; i++) {
      const c = speaker.candidates[i];
      if (i > 0) {
        text += ' · ';
      }
      text += `${c.name} ${MeetingFormats.confidencePercent(c.score)}`;
    }
    return text;
  }

  // ------------------------------------------------------------ UI

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(16)
            .fontColor(C_PRIMARY)
            .onClick(() => {
              router.back();
            })
          Text('会议详情')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.detail !== null) {
            Text('删除')
              .fontSize(13)
              .fontColor(C_DANGER)
              .padding({ left: 10, right: 4, top: 6, bottom: 6 })
              .onClick(() => {
                this.confirmDelete = true;
                this.showRename = false;
              })
          }
        }
        .width('100%')
        .padding({ top: 10 })

        if (this.loading && this.detail === null) {
          this.LoadingCard()
        } else if (this.error.length > 0 && this.detail === null) {
          this.ErrorCard()
        } else if (this.detail !== null) {
          this.OverviewCard()
          if (this.showRename) {
            this.RenamePanel()
          }
          if (this.confirmDelete) {
            this.DeletePanel()
          }
          this.ActionCard()
          if (this.exportOpen) {
            this.ExportPanel()
          }
          if (this.pendingSpeakers().length > 0) {
            this.PendingCard()
          }
          this.SpeakersCard()
          this.SummaryCard()
          this.TranscriptCard()
          Text('说话人识别基于声学特征辅助判断，最终以人工确认结果为准；AI 总结仅供整理参考，请结合原文核对。')
            .fontSize(11)
            .fontColor(C_HINT)
            .lineHeight(17)
            .width('100%')
            .padding({ bottom: 16 })
        }
        Text('')
          .height(6)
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
  LoadingCard() {
    Column({ space: 10 }) {
      LoadingProgress()
        .width(32)
        .height(32)
        .color(C_PRIMARY)
      Text('正在加载会议详情…')
        .fontSize(13)
        .fontColor(C_SUB)
    }
    .width('100%')
    .padding(24)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  ErrorCard() {
    Column({ space: 10 }) {
      Text(this.error)
        .fontSize(14)
        .fontColor(C_DANGER)
        .width('100%')
      Button('重试')
        .height(38)
        .fontSize(13)
        .fontColor('#FFFFFF')
        .backgroundColor(C_PRIMARY)
        .borderRadius(12)
        .onClick(() => {
          this.load(true);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  OverviewCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.detail!.meeting.title)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
          .layoutWeight(1)
        Text(MeetingFormats.meetingStatusLabel(this.detail!.meeting.status))
          .fontSize(11)
          .fontColor(this.statusColor(this.detail!.meeting.status))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(this.statusBg(this.detail!.meeting.status))
          .borderRadius(10)
      }
      .width('100%')

      Text(`${MeetingFormats.sourceLabel(this.detail!.meeting.source)} · ${MeetingFormats.formatMs(this.detail!.meeting.durationMs)} · ${this.detail!.meeting.speakerCount} 位说话人 · ${this.detail!.meeting.segmentCount} 段发言 · ${MeetingFormats.fileSizeLabel(this.detail!.meeting.fileSize)}`)
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')
      Text(`文件：${this.detail!.meeting.fileName} · 创建于 ${MeetingFormats.shortTime(this.detail!.meeting.createdAt)} · 转写版本 V${this.detail!.meeting.transcriptVersion}`)
        .fontSize(11)
        .fontColor(C_HINT)
        .width('100%')
      Text(this.detail!.meeting.storageProvider === 'oss'
        ? `音频存储：阿里云 OSS（${this.detail!.meeting.bucket}）`
        : `音频存储：${this.detail!.meeting.storageProvider === 'local' ? '本地调试存储' : this.detail!.meeting.storageProvider}（${this.detail!.meeting.bucket}）`)
        .fontSize(11)
        .fontColor(C_HINT)
        .width('100%')

      if (this.detail!.meeting.status === 'failed' && this.detail!.meeting.errorMessage.length > 0) {
        Text(this.detail!.meeting.errorMessage)
          .fontSize(12)
          .fontColor(C_DANGER)
          .lineHeight(18)
          .width('100%')
          .padding(10)
          .backgroundColor(C_DANGER_SOFT)
          .borderRadius(10)
      }
      if (this.detail!.meeting.summaryStatus === 'failed' && this.detail!.meeting.summaryError.length > 0) {
        Text(`总结生成失败：${this.detail!.meeting.summaryError}`)
          .fontSize(12)
          .fontColor(C_AMBER)
          .lineHeight(18)
          .width('100%')
          .padding(10)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(10)
      }
      if (this.detail!.meeting.status === 'transcribing' || this.detail!.meeting.status === 'summarizing' || this.detail!.meeting.status === 'stored') {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(C_PRIMARY)
          Text(this.detail!.meeting.status === 'summarizing' ? '转写完成，正在生成会议总结…' : '正在转写会议音频并区分说话人，完成后会自动刷新…')
            .fontSize(12)
            .fontColor(C_SUB)
            .layoutWeight(1)
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  RenamePanel() {
    Column({ space: 8 }) {
      Text('修改会议标题')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      TextInput({ text: this.renameTitle, placeholder: '请输入会议标题（不超过 160 字）' })
        .height(42)
        .fontSize(14)
        .fontColor(C_INK)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .maxLength(160)
        .onChange((value: string) => {
          this.renameTitle = value;
        })
      Row({ space: 8 }) {
        Button('取消')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(10)
          .onClick(() => {
            this.showRename = false;
          })
        Button(this.busy === 'rename' ? '保存中…' : '保存标题')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(10)
          .enabled(this.busy.length === 0)
          .onClick(() => {
            this.doRename();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  DeletePanel() {
    Row({ space: 8 }) {
      Text('确认删除该会议？音频对象、发言原文、说话人特征样本与总结会一并清理，且不可恢复')
        .fontSize(12)
        .fontColor(C_DANGER)
        .lineHeight(18)
        .layoutWeight(1)
      Button('取消')
        .height(34)
        .fontSize(12)
        .fontColor(C_SUB)
        .backgroundColor('#F1ECE1')
        .borderRadius(10)
        .onClick(() => {
          this.confirmDelete = false;
        })
      Button(this.busy === 'delete' ? '删除中…' : '确认删除')
        .height(34)
        .fontSize(12)
        .fontColor('#FFFFFF')
        .backgroundColor(C_DANGER)
        .borderRadius(10)
        .enabled(this.busy.length === 0)
        .onClick(() => {
          this.doDelete();
        })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(C_DANGER_SOFT)
    .borderRadius(12)
  }

  @Builder
  ActionCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('重命名')
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .onClick(() => {
            this.openRename();
          })
        Text(this.busy === 'retry' ? '重新提交中…' : '重试转写')
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .onClick(() => {
            this.doRetry();
          })
        Text(this.busy === 'summarize' ? '总结生成中…' : (this.detail!.summary !== null ? '重新总结' : '生成总结'))
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .onClick(() => {
            this.doSummarize();
          })
        Text('导出')
          .fontSize(12)
          .fontColor('#FFFFFF')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY)
          .borderRadius(10)
          .onClick(() => {
            this.exportOpen = !this.exportOpen;
          })
      }
      .width('100%')
      if (this.busy === 'summarize') {
        Text('正在根据当前发言原文（含人工校正）重新生成总结，请稍候…')
          .fontSize(12)
          .fontColor(C_AMBER)
          .width('100%')
      }
      if (this.busy === 'retry') {
        Text('正在清理旧转写并重新提交至转写服务，完成后自动刷新…')
          .fontSize(12)
          .fontColor(C_AMBER)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ExportPanel() {
    Column({ space: 8 }) {
      Text('导出会议纪要（含总结、待确认识别结果、按说话人整理原文与时间顺序时间戳原文）')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(18)
        .width('100%')
      Row({ space: 8 }) {
        Button(this.busy === 'export-md' ? '导出中…' : 'Markdown')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .enabled(this.busy.length === 0)
          .onClick(() => {
            this.doExport('md');
          })
        Button(this.busy === 'export-docx' ? '导出中…' : 'Word')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .enabled(this.busy.length === 0)
          .onClick(() => {
            this.doExport('docx');
          })
        Button(this.busy === 'export-xlsx' ? '导出中…' : 'Excel')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(10)
          .enabled(this.busy.length === 0)
          .onClick(() => {
            this.doExport('xlsx');
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  PendingCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('待确认的说话人识别结果')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(`${this.pendingSpeakers().length} 位待确认`)
          .fontSize(11)
          .fontColor(C_AMBER)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(10)
      }
      .width('100%')

      Text('以下为系统按已标记人员的声学特征匹配出的候选姓名，尚未确认；确认后会保存该说话人的声学特征，后续会议可自动关联姓名。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(18)
        .width('100%')

      ForEach(this.pendingSpeakers(), (speaker: MeetingSpeaker) => {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(`${speaker.autoLabel}（${speaker.speakerKey}）`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            Blank()
            Text(`相似度 ${MeetingFormats.confidencePercent(speaker.candidateScore)}`)
              .fontSize(12)
              .fontColor(C_AMBER)
          }
          .width('100%')

          Text(`候选姓名：${speaker.candidateName}${speaker.candidateAlias.length > 0 ? `（别名：${speaker.candidateAlias}）` : ''}`)
            .fontSize(13)
            .fontColor(C_INK)
            .width('100%')
          if (speaker.featureReason.length > 0 && speaker.featureStatus !== 'ok') {
            Text(`特征说明：${speaker.featureReason}`)
              .fontSize(11)
              .fontColor(C_HINT)
              .width('100%')
          }
          Row({ space: 8 }) {
            Button(this.busy === 'confirm-' + speaker.id ? '确认中…' : `确认是 ${speaker.candidateName}`)
              .layoutWeight(1)
              .height(36)
              .fontSize(12)
              .fontColor('#FFFFFF')
              .backgroundColor(C_PRIMARY)
              .borderRadius(10)
              .enabled(this.busy.length === 0)
              .onClick(() => {
                this.confirmPending(speaker);
              })
            Button('不是，改选')
              .height(36)
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
              .onClick(() => {
                this.openAssign(speaker);
              })
            Button(this.busy === 'reject-' + speaker.id ? '处理中…' : '忽略候选')
              .height(36)
              .fontSize(12)
              .fontColor(C_AMBER)
              .backgroundColor(C_AMBER_SOFT)
              .borderRadius(10)
              .enabled(this.busy.length === 0)
              .onClick(() => {
                this.rejectCandidate(speaker);
              })
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(12)
        .backgroundColor(C_AMBER_SOFT)
        .borderRadius(12)
      }, (speaker: MeetingSpeaker) => `pending_${speaker.id}_${speaker.candidatePersonId}_${speaker.candidateScore}_${speaker.recognitionStatus}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  SpeakersCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('说话人')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Text(`${this.detail!.speakers.length} 位`)
          .fontSize(12)
          .fontColor(C_SUB)
        Blank()
        Text('人员库')
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 10, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/MeetingPersonsPage' });
          })
      }
      .width('100%')

      if (this.detail!.speakers.length === 0) {
        Text('尚无说话人信息；转写完成后会在这里列出，并显示自动识别或待确认的候选。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      }

      ForEach(this.detail!.speakers, (speaker: MeetingSpeaker) => {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Circle({ width: 12, height: 12 })
              .fill(speaker.personColor.length > 0 ? speaker.personColor : C_SUB)
            Text(speaker.displayName)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            if (speaker.personAlias.length > 0) {
              Text(`别名：${speaker.personAlias}`)
                .fontSize(11)
                .fontColor(C_SUB)
            }
            Blank()
            Text(MeetingFormats.recognitionLabel(speaker.recognitionStatus))
              .fontSize(11)
              .fontColor(this.recognitionColor(speaker.recognitionStatus))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.recognitionBg(speaker.recognitionStatus))
              .borderRadius(10)
          }
          .width('100%')

          Text(`${speaker.segmentCount} 段发言 · 置信度 ${MeetingFormats.confidencePercent(speaker.confidence)} · ${MeetingFormats.featureLabel(speaker.featureStatus)}${speaker.featureStatus === 'ok' ? `（有效语音 ${MeetingFormats.formatMs(speaker.featureDurationMs)}）` : ''}`)
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
          if (speaker.personNotes.length > 0) {
            Text(`备注：${speaker.personNotes}`)
              .fontSize(11)
              .fontColor(C_SUB)
              .width('100%')
          }
          if (speaker.featureReason.length > 0 && speaker.featureStatus !== 'ok') {
            Text(`特征说明：${speaker.featureReason}`)
              .fontSize(11)
              .fontColor(C_AMBER)
              .lineHeight(17)
              .width('100%')
          }
          if (this.candidateSummary(speaker).length > 0) {
            Text(this.candidateSummary(speaker))
              .fontSize(11)
              .fontColor(speaker.recognitionStatus === 'pending' ? C_AMBER : C_HINT)
              .width('100%')
          }
          Row({ space: 8 }) {
            Text(this.assignSpeakerId === speaker.id ? '收起标注' : '标注 / 指定姓名')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
              .onClick(() => {
                this.openAssign(speaker);
              })
            if (this.detail!.speakers.length > 1) {
              Text(this.mergeFromId === speaker.id ? '收起合并' : '合并到其他说话人')
                .fontSize(12)
                .fontColor(C_AMBER)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor(C_AMBER_SOFT)
                .borderRadius(10)
                .onClick(() => {
                  this.toggleMerge(speaker.id);
                })
            }
          }
          .width('100%')

          if (this.assignSpeakerId === speaker.id) {
            this.AssignPanel(speaker)
          }
          if (this.mergeFromId === speaker.id) {
            this.MergePanel(speaker)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(12)
        .backgroundColor(C_INPUT)
        .borderRadius(14)
      }, (speaker: MeetingSpeaker) => `sp_${speaker.id}_${speaker.recognitionStatus}_${speaker.personId}_${speaker.displayName}_${speaker.candidatePersonId}_${speaker.segmentCount}_${speaker.personAlias}_${speaker.personNotes}_${speaker.featureStatus}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  AssignPanel(speaker: MeetingSpeaker) {
    Column({ space: 8 }) {
      Text('为这个说话人指定姓名')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      Text('从人员库选择已有人员，或新建人员；可同时维护别名与备注。保存后会将该说话人的声学特征保存到对应人员，后续会议自动匹配。')
        .fontSize(11)
        .fontColor(C_SUB)
        .lineHeight(17)
        .width('100%')

      if (this.detail!.persons.length > 0) {
        Text('人员库（点击选择，再点一次取消）')
          .fontSize(11)
          .fontColor(C_HINT)
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.detail!.persons, (person: MeetingPerson) => {
            Text(`${person.name}${person.alias.length > 0 ? `（${person.alias}）` : ''}`)
              .fontSize(12)
              .fontColor(this.assignPersonId === person.id ? '#FFFFFF' : C_INK)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(this.assignPersonId === person.id ? C_PRIMARY : '#FFFFFF')
              .borderRadius(12)
              .border({ width: 1, color: this.assignPersonId === person.id ? C_PRIMARY : C_LINE })
              .margin({ right: 6, bottom: 6 })
              .onClick(() => {
                if (this.assignPersonId === person.id) {
                  this.assignPersonId = 0;
                } else {
                  this.assignPersonId = person.id;
                  this.assignAlias = person.alias;
                  this.assignNotes = person.notes;
                  this.assignNewName = '';
                }
              })
          }, (person: MeetingPerson) => `ap_${person.id}`)
        }
        .width('100%')
      }

      if (this.assignPersonId === 0) {
        TextInput({ text: this.assignNewName, placeholder: '新建人员姓名（如：张伟）' })
          .height(40)
          .fontSize(13)
          .fontColor(C_INK)
          .backgroundColor('#FFFFFF')
          .borderRadius(10)
          .maxLength(80)
          .border({ width: 1, color: C_LINE })
          .onChange((value: string) => {
            this.assignNewName = value;
          })
      }
      TextInput({ text: this.assignAlias, placeholder: '别名（可选，如：老张）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor('#FFFFFF')
        .borderRadius(10)
        .maxLength(120)
        .border({ width: 1, color: C_LINE })
        .onChange((value: string) => {
          this.assignAlias = value;
        })
      TextInput({ text: this.assignNotes, placeholder: '备注（可选，如：产品经理 / 负责发布）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor('#FFFFFF')
        .borderRadius(10)
        .maxLength(500)
        .border({ width: 1, color: C_LINE })
        .onChange((value: string) => {
          this.assignNotes = value;
        })

      Row({ space: 8 }) {
        Button(this.assignSaving ? '保存中…' : '保存标注')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(10)
          .enabled(!this.assignSaving && this.busy.length === 0)
          .onClick(() => {
            this.submitAssign(speaker);
          })
        if (speaker.personId !== null || speaker.recognitionStatus !== 'unassigned') {
          Button('解除关联')
            .height(38)
            .fontSize(12)
            .fontColor(C_DANGER)
            .backgroundColor(C_DANGER_SOFT)
            .borderRadius(10)
            .enabled(!this.assignSaving && this.busy.length === 0)
            .onClick(() => {
              this.rejectCandidate(speaker);
            })
        }
        Button('取消')
          .height(38)
          .fontSize(12)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(10)
          .onClick(() => {
            this.assignSpeakerId = 0;
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .backgroundColor(C_PRIMARY_SOFT)
    .borderRadius(12)
  }

  @Builder
  MergePanel(speaker: MeetingSpeaker) {
    Column({ space: 8 }) {
      Text('把该说话人的全部发言片段合并到另一位说话人（用于同一人被分成两个说话人的情况）；源说话人及其特征样本会被清理。')
        .fontSize(11)
        .fontColor(C_SUB)
        .lineHeight(17)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.mergeTargets(speaker.id), (target: MeetingSpeaker) => {
          Text(`合并到 ${target.displayName}`)
            .fontSize(12)
            .fontColor(C_AMBER)
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .backgroundColor('#FFFFFF')
            .borderRadius(12)
            .border({ width: 1, color: C_LINE })
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.doMerge(speaker.id, target);
            })
        }, (target: MeetingSpeaker) => `mt_${speaker.id}_${target.id}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .backgroundColor(C_AMBER_SOFT)
    .borderRadius(12)
  }

  @Builder
  SummaryCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('会议总结')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        if (this.detail!.summary !== null) {
          Text(this.detail!.summary!.aiGenerated ? 'AI 生成' : '本地规则摘录')
            .fontSize(11)
            .fontColor(this.detail!.summary!.aiGenerated ? C_PRIMARY : C_AMBER)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(this.detail!.summary!.aiGenerated ? C_PRIMARY_SOFT : C_AMBER_SOFT)
            .borderRadius(10)
        }
      }
      .width('100%')

      if (this.detail!.summary === null) {
        Text(this.detail!.meeting.summaryStatus === 'generating' ? '正在生成会议总结…' : '暂无总结；转写完成后会自动生成，也可以点击上方「生成总结」。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(19)
          .width('100%')
      } else {
        if (this.detail!.summary!.note.length > 0) {
          Text(this.detail!.summary!.note)
            .fontSize(11)
            .fontColor(C_AMBER)
            .lineHeight(17)
            .width('100%')
            .padding(10)
            .backgroundColor(C_AMBER_SOFT)
            .borderRadius(10)
        }
        if (this.detail!.summary!.summary.length > 0) {
          Text('摘要')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .width('100%')
          Text(this.detail!.summary!.summary)
            .fontSize(13)
            .fontColor(C_INK)
            .lineHeight(21)
            .width('100%')
        }
        if (this.detail!.summary!.keyPoints.length > 0) {
          this.BulletBlock('关键要点', this.detail!.summary!.keyPoints)
        }
        if (this.detail!.summary!.decisions.length > 0) {
          this.BulletBlock('明确决定 / 共识', this.detail!.summary!.decisions)
        }
        if (this.detail!.summary!.actionItems.length > 0) {
          Text('待办事项')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .width('100%')
          ForEach(this.detail!.summary!.actionItems, (item: MeetingActionItem, index: number) => {
            Column({ space: 4 }) {
              Text(`${index + 1}. ${item.action}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
                .width('100%')
              Text(`负责人：${item.owner.length > 0 ? item.owner : '待定'} · 时间：${item.dueHint.length > 0 ? item.dueHint : '待定'}${item.priority.length > 0 ? ` · 优先级：${item.priority}` : ''}`)
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
              if (item.rationale.length > 0) {
                Text(`依据：${item.rationale}`)
                  .fontSize(11)
                  .fontColor(C_HINT)
                  .lineHeight(17)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(10)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
          }, (item: MeetingActionItem, index: number) => `act_${index}_${item.action}_${item.owner}_${item.dueHint}`)
        }
        if (this.detail!.summary!.speakerViewpoints.length > 0) {
          Text('各说话人观点')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .width('100%')
          ForEach(this.detail!.summary!.speakerViewpoints, (vp: MeetingSpeakerViewpoint) => {
            Column({ space: 4 }) {
              Text(vp.speakerName)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_PRIMARY)
                .width('100%')
              if (vp.standpoint.length > 0) {
                Text(vp.standpoint)
                  .fontSize(12)
                  .fontColor(C_INK)
                  .lineHeight(19)
                  .width('100%')
              }
              ForEach(vp.keyPoints, (point: string, idx: number) => {
                Text(`· ${point}`)
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .lineHeight(18)
                  .width('100%')
              }, (point: string, idx: number) => `vp_${idx}_${point}`)
            }
            .width('100%')
            .padding(10)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
          }, (vp: MeetingSpeakerViewpoint, index: number) => `vp_${index}_${vp.speakerName}`)
        }
        if (this.detail!.summary!.openQuestions.length > 0) {
          this.BulletBlock('未决问题', this.detail!.summary!.openQuestions)
        }
        if (this.detail!.summary!.risks.length > 0) {
          this.BulletBlock('风险提示', this.detail!.summary!.risks)
        }
        if (this.detail!.summary!.generatedAt !== null && this.detail!.summary!.generatedAt !== undefined) {
          Text(`总结生成时间：${MeetingFormats.shortTime(this.detail!.summary!.generatedAt)}`)
            .fontSize(11)
            .fontColor(C_HINT)
            .width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  BulletBlock(title: string, items: string[]) {
    Column({ space: 4 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      ForEach(items, (item: string, idx: number) => {
        Text(`· ${item}`)
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(19)
          .width('100%')
      }, (item: string, idx: number) => `${title}_${idx}_${item}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  TranscriptCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('会议发言原文')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Text(`共 ${this.detail!.meeting.segmentCount} 段`)
          .fontSize(12)
          .fontColor(C_SUB)
        Blank()
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('按说话人整理')
          .fontSize(12)
          .fontWeight(this.transcriptMode === 'speaker' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.transcriptMode === 'speaker' ? '#FFFFFF' : C_PRIMARY)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .backgroundColor(this.transcriptMode === 'speaker' ? C_PRIMARY : C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.transcriptMode = 'speaker';
          })
        Text('时间线（带时间戳）')
          .fontSize(12)
          .fontWeight(this.transcriptMode === 'timeline' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.transcriptMode === 'timeline' ? '#FFFFFF' : C_PRIMARY)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .backgroundColor(this.transcriptMode === 'timeline' ? C_PRIMARY : C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.transcriptMode = 'timeline';
          })
      }
      .width('100%')

      if (this.detail!.segments.length === 0) {
        Text(this.detail!.meeting.status === 'failed' ? '转写未完成，请查看上方失败原因并重试。' : '暂无发言原文；转写完成后会自动显示带时间戳的原文。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(19)
          .width('100%')
      } else if (this.transcriptMode === 'speaker') {
        ForEach(this.detail!.speakerGroups, (group: MeetingSpeakerGroup) => {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Circle({ width: 10, height: 10 })
                .fill(group.speakerColor.length > 0 ? group.speakerColor : C_SUB)
              Text(group.speakerName)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              if (group.speakerAlias.length > 0) {
                Text(`（${group.speakerAlias}）`)
                  .fontSize(11)
                  .fontColor(C_SUB)
              }
              Text(MeetingFormats.recognitionLabel(group.recognitionStatus))
                .fontSize(10)
                .fontColor(this.recognitionColor(group.recognitionStatus))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor(this.recognitionBg(group.recognitionStatus))
                .borderRadius(8)
              Blank()
              Text(`${group.segmentCount} 段 · ${MeetingFormats.formatMs(group.totalDurationMs)}`)
                .fontSize(11)
                .fontColor(C_HINT)
            }
            .width('100%')

            ForEach(group.segments, (seg: MeetingSegment) => {
              this.SegmentBlock(seg)
            }, (seg: MeetingSegment) => `sg_${seg.id}_${seg.text}_${seg.note}_${seg.speakerId}_${seg.textEdited}_${seg.recognitionStatus}`)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(12)
          .backgroundColor(C_INPUT)
          .borderRadius(14)
        }, (group: MeetingSpeakerGroup) => `grp_${group.speakerId}_${group.speakerName}_${group.segmentCount}_${group.recognitionStatus}_${group.totalDurationMs}`)
      } else {
        ForEach(this.detail!.segments, (seg: MeetingSegment) => {
          this.SegmentBlock(seg)
        }, (seg: MeetingSegment) => `tl_${seg.id}_${seg.text}_${seg.note}_${seg.speakerId}_${seg.beginMs}_${seg.textEdited}_${seg.recognitionStatus}`)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  SegmentBlock(seg: MeetingSegment) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(`${seg.beginLabel} - ${seg.endLabel}`)
          .fontSize(11)
          .fontColor(C_HINT)
        if (this.transcriptMode === 'timeline') {
          Text(seg.speakerName)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(seg.speakerColor.length > 0 ? seg.speakerColor : C_PRIMARY)
        }
        if (seg.textEdited) {
          Text('已人工校正')
            .fontSize(10)
            .fontColor(C_PRIMARY)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(8)
        }
        Blank()
        Text(this.editSegmentId === seg.id ? '收起' : '编辑')
          .fontSize(11)
          .fontColor(C_PRIMARY)
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            this.openSegment(seg);
          })
      }
      .width('100%')

      Text(seg.text)
        .fontSize(13)
        .fontColor(C_INK)
        .lineHeight(21)
        .width('100%')
      if (seg.note.length > 0) {
        Text(`备注：${seg.note}`)
          .fontSize(11)
          .fontColor(C_AMBER)
          .lineHeight(17)
          .width('100%')
      }
      if (this.editSegmentId === seg.id) {
        this.SegmentEditor(seg)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .backgroundColor(this.transcriptMode === 'timeline' ? C_INPUT : '#FFFFFF')
    .borderRadius(10)
  }

  @Builder
  SegmentEditor(seg: MeetingSegment) {
    Column({ space: 8 }) {
      Text('校正发言原文')
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      TextArea({ text: this.editText, placeholder: '发言原文（不超过 4000 字）' })
        .height(88)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor('#FFFFFF')
        .borderRadius(10)
        .maxLength(4000)
        .onChange((value: string) => {
          this.editText = value;
        })
      TextInput({ text: this.editNote, placeholder: '备注（可选，如：口误已修正 / 需要跟进）' })
        .height(38)
        .fontSize(12)
        .fontColor(C_INK)
        .backgroundColor('#FFFFFF')
        .borderRadius(10)
        .maxLength(1000)
        .onChange((value: string) => {
          this.editNote = value;
        })
      Text('归属说话人（点击可把该片段移动到其他说话人）')
        .fontSize(11)
        .fontColor(C_HINT)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.detail!.speakers, (speaker: MeetingSpeaker) => {
          Text(speaker.displayName)
            .fontSize(12)
            .fontColor(this.editSpeakerId === speaker.id ? '#FFFFFF' : C_INK)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(this.editSpeakerId === speaker.id ? C_PRIMARY : '#FFFFFF')
            .borderRadius(12)
            .border({ width: 1, color: this.editSpeakerId === speaker.id ? C_PRIMARY : C_LINE })
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.editSpeakerId = speaker.id;
            })
        }, (speaker: MeetingSpeaker) => `es_${seg.id}_${speaker.id}`)
      }
      .width('100%')
      Row({ space: 8 }) {
        Button(this.segmentSaving ? '保存中…' : '保存修改')
          .layoutWeight(1)
          .height(36)
          .fontSize(12)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(10)
          .enabled(!this.segmentSaving)
          .onClick(() => {
            this.saveSegment(seg);
          })
        Button('取消')
          .height(36)
          .fontSize(12)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(10)
          .onClick(() => {
            this.closeSegment();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(C_PRIMARY_SOFT)
    .borderRadius(10)
  }
}
