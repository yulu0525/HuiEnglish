import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ApiClient, MeetingListItem, MeetingDetail } from '../core/http/ApiClient';
import { MeetingFiles, PickedAudio } from '../core/meeting/MeetingFiles';
import { MeetingFormats } from '../core/meeting/MeetingFormats';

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
 * 会议列表页：录制新会议 / 上传会议音频文件（服务端存入阿里云 OSS 后自动转写、区分说话人、生成总结），
 * 查看历史会议与待确认说话人数量，进入详情做人工标注与校正。
 */
@Entry
@Component
struct MeetingListPage {
  @State loggedIn: boolean = true;
  @State loading: boolean = false;
  @State error: string = '';
  @State meetings: MeetingListItem[] = [];
  @State uploading: boolean = false;
  @State uploadName: string = '';
  @State uploadError: string = '';
  private ctx: common.UIAbilityContext | null = null;
  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.loggedIn = ApiClient.isLoggedIn();
    this.refresh();
  }

  onPageShow(): void {
    this.loggedIn = ApiClient.isLoggedIn();
    if (this.loggedIn) {
      this.refresh();
    }
  }

  aboutToDisappear(): void {
    this.stopPolling();
  }

  private async refresh(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      this.loggedIn = false;
      this.loading = false;
      return;
    }
    this.loggedIn = true;
    this.loading = true;
    this.error = '';
    try {
      this.meetings = await ApiClient.listMeetings();
      this.syncPolling();
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载会议列表失败，请稍后重试';
    } finally {
      this.loading = false;
    }
  }

  private hasProcessing(): boolean {
    for (let i = 0; i < this.meetings.length; i++) {
      const st: string = this.meetings[i].status;
      if (st === 'stored' || st === 'transcribing' || st === 'summarizing') {
        return true;
      }
    }
    return false;
  }

  private syncPolling(): void {
    if (this.hasProcessing()) {
      if (this.pollTimer < 0) {
        this.pollTimer = setInterval(() => {
          this.refreshQuietly();
        }, 4000);
      }
    } else {
      this.stopPolling();
    }
  }

  private stopPolling(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private async refreshQuietly(): Promise<void> {
    if (!ApiClient.isLoggedIn() || this.loading) {
      return;
    }
    try {
      this.meetings = await ApiClient.listMeetings();
      if (!this.hasProcessing()) {
        this.stopPolling();
      }
    } catch (e) {
      console.warn(`[MeetingListPage] quiet refresh failed: ${JSON.stringify(e)}`);
    }
  }

  private async pickAndUpload(): Promise<void> {
    if (this.uploading) {
      return;
    }
    if (this.ctx === null) {
      this.uploadError = '页面未就绪，请稍后重试';
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      promptAction.showToast({ message: '请先登录后再上传会议音频' });
      return;
    }
    this.uploadError = '';
    let picked: PickedAudio | null = null;
    try {
      picked = await MeetingFiles.pickAudio(this.ctx);
    } catch (e) {
      const err: Error = e as Error;
      this.uploadError = err.message.length > 0 ? err.message : '选择音频文件失败';
      return;
    }
    if (picked === null) {
      return;
    }
    this.uploading = true;
    this.uploadName = picked.fileName;
    try {
      const title: string = MeetingFiles.baseName(picked.fileName);
      const detail: MeetingDetail = await ApiClient.uploadMeeting(picked.fileName, title, 'upload', 0,
        picked.contentType, picked.data);
      promptAction.showToast({ message: '音频上传成功，正在转写与总结' });
      router.pushUrl({ url: 'pages/MeetingDetailPage', params: { meetingId: detail.meeting.id } });
    } catch (e) {
      const err: Error = e as Error;
      this.uploadError = err.message.length > 0 ? err.message : '上传失败，请检查网络后重试';
    } finally {
      this.uploading = false;
      this.uploadName = '';
    }
  }

  private openMeeting(id: number): void {
    router.pushUrl({ url: 'pages/MeetingDetailPage', params: { meetingId: id } });
  }

  private statusTextColor(status: string): string {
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

  private statusBgColor(status: string): string {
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
          Text('会议录音与转写')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          Text('人员库')
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .padding({ left: 8, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              router.pushUrl({ url: 'pages/MeetingPersonsPage' });
            })
        }
        .width('100%')
        .padding({ top: 10 })

        if (!this.loggedIn) {
          Column({ space: 8 }) {
            Text('请先登录')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text('会议录音、音频上传、转写总结与说话人特征保存需要登录账号。请到「AI」页登录后再进入。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(19)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(16)
        } else {
          // 新建会议卡片
          Column({ space: 10 }) {
            Text('新建会议记录')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text('录制会议或上传已有音频文件；音频保存到阿里云 OSS，服务端自动转写为带时间戳的发言原文、区分不同说话人并生成归纳总结。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(19)
            Row({ space: 8 }) {
              Button('录制会议')
                .layoutWeight(1)
                .height(44)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .backgroundColor(C_PRIMARY)
                .borderRadius(12)
                .onClick(() => {
                  router.pushUrl({ url: 'pages/MeetingRecordPage' });
                })
              Button(this.uploading ? '上传中…' : '上传音频文件')
                .layoutWeight(1)
                .height(44)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(12)
                .enabled(!this.uploading)
                .onClick(() => {
                  this.pickAndUpload();
                })
            }
            .width('100%')

            if (this.uploading) {
              Row({ space: 8 }) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color(C_PRIMARY)
                Text(`正在上传并提交转写：${this.uploadName}`)
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .layoutWeight(1)
              }
              .width('100%')
            }
            if (this.uploadError.length > 0) {
              Text(this.uploadError)
                .fontSize(12)
                .fontColor(C_DANGER)
                .lineHeight(18)
                .width('100%')
            }
            Text('支持 WAV / MP3 / M4A / AAC / FLAC / OGG / AMR，单个文件不超过 200MB；转写完成后可在详情页人工确认说话人、校正原文并导出纪要。')
              .fontSize(11)
              .fontColor(C_HINT)
              .lineHeight(17)
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })

          // 列表头
          Column({ space: 8 }) {
            Text('历史会议')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
              .width('100%')
            Text(this.loading ? '加载中…' : '刷新')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
              .onClick(() => {
                this.refresh();
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (this.error.length > 0) {
            Row() {
              Text(this.error)
                .fontSize(12)
                .fontColor(C_DANGER)
                .layoutWeight(1)
              Text('重试')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
                .padding({ left: 10, right: 4, top: 4, bottom: 4 })
                .onClick(() => {
                  this.refresh();
                })
            }
            .width('100%')
            .padding(12)
            .backgroundColor(C_DANGER_SOFT)
            .borderRadius(12)
          }

          if (!this.loading && this.meetings.length === 0 && this.error.length === 0) {
            Column({ space: 6 }) {
              Text('还没有会议记录')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
              Text('录制一段会议，或上传已有的会议音频文件，系统会自动转写并整理发言人、总结与待办。')
                .fontSize(12)
                .fontColor(C_SUB)
                .lineHeight(19)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
          }

          ForEach(this.meetings, (item: MeetingListItem) => {
            Column({ space: 8 }) {
            Column({ space: 8 }) {
              Text(item.title)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(MeetingFormats.meetingStatusLabel(item.status))
                .fontSize(11)
                .fontColor(this.statusTextColor(item.status))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(this.statusBgColor(item.status))
                .borderRadius(10)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Text(`${MeetingFormats.sourceLabel(item.source)} · ${MeetingFormats.formatMs(item.durationMs)} · ${item.speakerCount} 位说话人 · ${item.segmentCount} 段 · ${MeetingFormats.fileSizeLabel(item.fileSize)}`)
              .fontSize(12)
              .fontColor(C_SUB)
              .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              if (item.pendingSpeakerCount > 0) {
                Text(`${item.pendingSpeakerCount} 位说话人待确认`)
                  .fontSize(11)
                  .fontColor(C_AMBER)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor(C_AMBER_SOFT)
                  .borderRadius(10)
                  .margin({ right: 8, bottom: 4 })
              }
              if (item.summaryStatus === 'completed') {
                Text('总结已完成')
                  .fontSize(11)
                  .fontColor(C_PRIMARY)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor(C_PRIMARY_SOFT)
                  .borderRadius(10)
                  .margin({ right: 8, bottom: 4 })
              }
              Text(MeetingFormats.shortTime(item.createdAt))
                .fontSize(11)
                .fontColor(C_HINT)
                .margin({ bottom: 4 })
            }
            .width('100%')

              if (item.status === 'failed' && item.errorMessage.length > 0) {
                Text(item.errorMessage)
                  .fontSize(11)
                  .fontColor(C_DANGER)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
            .onClick(() => {
              this.openMeeting(item.id);
            })
          }, (item: MeetingListItem) => `${item.id}_${item.status}_${item.summaryStatus}_${item.pendingSpeakerCount}_${item.updatedAt}`)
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
}
