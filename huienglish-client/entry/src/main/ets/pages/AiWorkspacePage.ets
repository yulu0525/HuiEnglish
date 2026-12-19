import { router, promptAction } from '@kit.ArkUI';
import {
  ApiClient,
  MeetingListItem,
  WorkspaceNote,
  WorkspaceOverview
} from '../core/http/ApiClient';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';
import { VoiceSession } from '../core/speech/VoiceSession';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_BLUE_SOFT: string = '#E9EEF6';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

/**
 * 底部「AI」菜单的工作台首页：
 * 以模块列表呈现 语音拾取 / 会议录音与转写总结 / 长文本与文件分析 三个入口（点击进入各自页面），
 * 下方展示最近记录；项目与主题管理在右上角「项目与主题」入口。
 */
@Component
export struct AiWorkspaceView {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop @Watch('onRefreshSignal') refreshTick: number = 0;
  @State loggedIn: boolean = false;
  @State loading: boolean = false;
  @State error: string = '';
  @State notes: WorkspaceNote[] = [];
  @State pendingMeetings: number = 0;
  @State showAllNotes: boolean = false;

  // 语音拾取由语音页发起，这里只读取共享状态展示进行中的提示
  @StorageProp('aiVoiceRecording') voiceRecording: boolean = false;
  @StorageProp('aiVoiceRecognizing') voiceRecognizing: boolean = false;
  @StorageProp('aiVoiceElapsed') voiceElapsed: number = 0;

  aboutToAppear(): void {
    VoiceSession.init();
    this.reload();
  }

  onActiveChanged(): void {
    if (this.active) {
      VoiceSession.init();
      this.reload();
    }
  }

  onRefreshSignal(): void {
    if (this.active) {
      VoiceSession.init();
      this.reload();
    }
  }

  private async reload(): Promise<void> {
    const logged: boolean = ApiClient.isLoggedIn();
    this.loggedIn = logged;
    if (!logged) {
      this.notes = [];
      this.pendingMeetings = 0;
      this.error = '';
      this.showAllNotes = false;
      return;
    }
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.error = '';
    try {
      const data: WorkspaceOverview = await ApiClient.workspaceOverview();
      this.notes = data.notes !== undefined && data.notes !== null ? data.notes : [];
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载工作台失败';
    } finally {
      this.loading = false;
    }
    await this.refreshMeetingBadge();
  }

  /** 会议模块行的「待确认 N」角标：仅统计待人工确认的说话人数量，失败不影响首页 */
  private async refreshMeetingBadge(): Promise<void> {
    try {
      const meetings: MeetingListItem[] = await ApiClient.listMeetings();
      let count: number = 0;
      for (const m of meetings) {
        if (m.pendingSpeakerCount > 0) {
          count += m.pendingSpeakerCount;
        }
      }
      this.pendingMeetings = count;
    } catch (e) {
      console.warn(`[AiWorkspace] load meeting badge failed: ${JSON.stringify(e)}`);
    }
  }

  private visibleNotes(): WorkspaceNote[] {
    if (this.showAllNotes) {
      return this.notes;
    }
    return this.notes.slice(0, 5);
  }

  private ensureLoggedIn(): boolean {
    if (ApiClient.isLoggedIn()) {
      this.loggedIn = true;
      return true;
    }
    promptAction.showToast({ message: '请先登录后再使用 AI 工作台' });
    return false;
  }

  private goLogin(): void {
    router.pushUrl({ url: 'pages/LoginPage' });
  }

  private openVoice(): void {
    router.pushUrl({ url: 'pages/AiVoicePage' });
  }

  private openMeeting(): void {
    if (!this.ensureLoggedIn()) {
      return;
    }
    router.pushUrl({ url: 'pages/MeetingListPage' });
  }

  private openTextFile(): void {
    if (!this.ensureLoggedIn()) {
      return;
    }
    router.pushUrl({ url: 'pages/AiTextFilePage' });
  }

  private openCatalog(): void {
    if (!this.ensureLoggedIn()) {
      return;
    }
    router.pushUrl({ url: 'pages/AiCatalogPage' });
  }

  private openNote(id: number): void {
    router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: id } });
  }

  // ------------------------------------------------------------ UI

  build() {
    Scroll() {
      Column({ space: 14 }) {
        this.Header()
        if (!this.loggedIn) {
          this.LoginBanner()
        }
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
                this.reload();
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(C_DANGER_SOFT)
          .borderRadius(12)
        }
        this.ModuleList()
        this.RecentCard()
        Text('')
          .height(10)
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
  Header() {
    Row({ space: 6 }) {
      Column({ space: 2 }) {
        Text('AI 工作台')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Text('语音 · 会议 · 长文，按模块进入')
          .fontSize(12)
          .fontColor(C_SUB)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.loggedIn) {
        Text('项目与主题')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.openCatalog();
          })
        Text(this.loading ? '刷新中' : '刷新')
          .fontSize(11)
          .fontColor(C_PRIMARY)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.reload();
          })
      } else {
        Text('去登录')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(C_PRIMARY)
          .borderRadius(12)
          .onClick(() => {
            this.goLogin();
          })
      }
    }
    .width('100%')
  }

  @Builder
  LoginBanner() {
    Column({ space: 8 }) {
      Text('登录后把语音、会议与文件记录同步到云端')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_INK)
        .width('100%')
      Text('语音拾取可先体验；保存、AI 分析、会议转写总结、项目与主题需要登录账号。')
        .fontSize(12)
        .fontColor(C_SUB)
        .lineHeight(18)
        .width('100%')
      Button('去登录 / 注册')
        .height(38)
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor(C_PRIMARY)
        .borderRadius(12)
        .onClick(() => {
          this.goLogin();
        })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_AMBER_SOFT)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ModuleList() {
    Column({ space: 10 }) {
      Row() {
        Text('模块')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_SUB)
        Blank()
        Text('选择模块进入')
          .fontSize(11)
          .fontColor(C_HINT)
      }
      .width('100%')

      // 1. 语音拾取
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Row() {
          }
          .width(42)
          .height(42)
          .borderRadius(14)
          .backgroundColor(C_PRIMARY_SOFT)
          Text('🎙')
            .fontSize(20)
        }
        .width(42)
        .height(42)

        Column({ space: 3 }) {
          Text('语音拾取 · 转文字')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.voiceRecording && !this.voiceRecognizing) {
            Row({ space: 5 }) {
              Circle({ width: 8, height: 8 })
                .fill(C_DANGER)
              Text(`正在拾取 ${WorkspaceFiles.durationLabel(this.voiceElapsed)}`)
                .fontSize(12)
                .fontColor(C_DANGER)
            }
            .width('100%')
          } else if (this.voiceRecognizing) {
            Text('正在生成文字…')
              .fontSize(12)
              .fontColor(C_AMBER)
              .width('100%')
          } else {
            Text('说一句就记下，支持持续拾取与后台录音')
              .fontSize(12)
              .fontColor(C_SUB)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(20)
          .fontColor(this.voiceRecording ? C_DANGER : C_SUB)
      }
      .width('100%')
      .padding(14)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(C_CARD)
      .borderRadius(18)
      .border({ width: this.voiceRecording ? 1.5 : 1, color: this.voiceRecording ? C_DANGER : C_LINE })
      .onClick(() => {
        this.openVoice();
      })

      // 2. 会议录音与转写总结
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Row() {
          }
          .width(42)
          .height(42)
          .borderRadius(14)
          .backgroundColor(C_AMBER_SOFT)
          Text('📝')
            .fontSize(20)
        }
        .width(42)
        .height(42)

        Column({ space: 3 }) {
          Text('会议录音与转写总结')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text('录制或上传音频 → 带时间戳原文 · 区分说话人 · 归纳总结')
            .fontSize(12)
            .fontColor(C_SUB)
            .maxLines(2)
            .lineHeight(17)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.pendingMeetings > 0) {
          Text(`待确认 ${this.pendingMeetings}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_AMBER)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .backgroundColor(C_AMBER_SOFT)
            .borderRadius(8)
        }
        Text('›')
          .fontSize(20)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding(14)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(C_CARD)
      .borderRadius(18)
      .border({ width: 1, color: C_LINE })
      .onClick(() => {
        this.openMeeting();
      })

      // 3. 长文本 / 文件分析
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Row() {
          }
          .width(42)
          .height(42)
          .borderRadius(14)
          .backgroundColor(C_BLUE_SOFT)
          Text('📄')
            .fontSize(20)
        }
        .width(42)
        .height(42)

        Column({ space: 3 }) {
          Text('长文本 / 文件分析')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text('粘贴长文或选择文件，AI 提炼要点并生成笔记')
            .fontSize(12)
            .fontColor(C_SUB)
            .maxLines(2)
            .lineHeight(17)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(20)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding(14)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(C_CARD)
      .borderRadius(18)
      .border({ width: 1, color: C_LINE })
      .onClick(() => {
        this.openTextFile();
      })
    }
    .width('100%')
  }

  @Builder
  RecentCard() {
    Column({ space: 10 }) {
      Row() {
        Text('最近记录')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(`${this.notes.length} 条`)
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')

      if (this.loading && this.notes.length === 0) {
        Text('正在加载工作台…')
          .fontSize(12)
          .fontColor(C_SUB)
          .padding({ top: 8, bottom: 8 })
          .width('100%')
      } else if (this.notes.length === 0) {
        Text('还没有记录。进入上方「语音拾取 · 转文字」说一句话，或到「长文本 / 文件分析」粘贴一段文字试试。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      } else {
        ForEach(this.visibleNotes(), (note: WorkspaceNote) => {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text(WorkspaceFiles.noteTypeLabel(note.noteType))
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(note.noteType === 'project_idea' ? C_AMBER : C_PRIMARY)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .backgroundColor(note.noteType === 'project_idea' ? C_AMBER_SOFT : C_PRIMARY_SOFT)
                .borderRadius(8)
              Text(note.title)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (note.analysis !== null && note.analysis !== undefined) {
                Text('已分析')
                  .fontSize(10)
                  .fontColor(C_PRIMARY)
              }
            }
            .width('100%')

            Text(note.content)
              .fontSize(12)
              .fontColor(C_SUB)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(18)
              .width('100%')

            Row({ space: 8 }) {
              Text(WorkspaceFiles.sourceLabel(note.source))
                .fontSize(10)
                .fontColor(C_HINT)
              if (note.projectName !== null && note.projectName !== undefined && note.projectName.length > 0) {
                Text(`项目：${note.projectName}`)
                  .fontSize(10)
                  .fontColor(C_SUB)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 100 })
              }
              if (note.topicName !== null && note.topicName !== undefined && note.topicName.length > 0) {
                Text(`主题：${note.topicName}`)
                  .fontSize(10)
                  .fontColor(C_AMBER)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 100 })
              }
              Blank()
              Text(WorkspaceFiles.shortTime(note.createdAt))
                .fontSize(10)
                .fontColor(C_HINT)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#FBF8F1')
          .borderRadius(13)
          .onClick(() => {
            this.openNote(note.id);
          })
        }, (note: WorkspaceNote) => `${note.id}_${note.analyzedAt}_${note.updatedAt}`)

        if (this.notes.length > 5) {
          Text(this.showAllNotes ? '收起' : `展开全部 ${this.notes.length} 条`)
            .fontSize(12)
            .fontColor(C_PRIMARY)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 2, bottom: 2 })
            .onClick(() => {
              this.showAllNotes = !this.showAllNotes;
            })
        }
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }
}
