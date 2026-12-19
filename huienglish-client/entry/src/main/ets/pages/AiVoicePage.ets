import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  WorkspaceNote,
  WorkspaceOverview,
  WorkspaceProject,
  WorkspaceTopic
} from '../core/http/ApiClient';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';
import { VoiceSession } from '../core/speech/VoiceSession';
import { WorkspaceAssociationPicker } from '../components/WorkspaceAssociationPicker';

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

/**
 * 语音拾取 · 转文字：
 * 持续拾取并转写为文字（支持后台/息屏继续），可修改文本、选择记录类型与关联项目/主题，
 * 仅保存记录或保存并触发 AI 分析。
 * 拾取状态通过 VoiceSession 写入 AppStorage，返回工作台后仍在后台继续，首页同步显示拾取状态。
 */
@Entry
@Component
struct AiVoicePage {
  @StorageProp('aiVoiceRecording') recording: boolean = false;
  @StorageProp('aiVoiceRecognizing') recognizing: boolean = false;
  @StorageProp('aiVoiceElapsed') voiceElapsed: number = 0;
  @StorageLink('aiVoiceText') voiceText: string = '';
  @StorageProp('aiVoiceError') voiceError: string = '';
  @StorageProp('aiVoiceNotice') voiceNotice: string = '';

  @State loggedIn: boolean = false;
  @State noteType: string = 'daily_task';
  @State submitting: boolean = false;
  @State projects: WorkspaceProject[] = [];
  @State topics: WorkspaceTopic[] = [];
  @State assocProjectId: number = 0;
  @State assocTopicId: number = 0;

  private ctx: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    VoiceSession.init();
    this.reload();
  }

  onPageShow(): void {
    VoiceSession.syncFromRecognizer();
    this.reload();
  }

  private async reload(): Promise<void> {
    const logged: boolean = ApiClient.isLoggedIn();
    this.loggedIn = logged;
    if (!logged) {
      this.projects = [];
      this.topics = [];
      return;
    }
    try {
      const data: WorkspaceOverview = await ApiClient.workspaceOverview();
      this.projects = data.projects !== undefined && data.projects !== null ? data.projects : [];
      this.topics = data.topics !== undefined && data.topics !== null ? data.topics : [];
      if (this.assocProjectId !== 0 && !this.containsProject(this.assocProjectId)) {
        this.assocProjectId = 0;
      }
      if (this.assocTopicId !== 0 && !this.containsTopic(this.assocTopicId)) {
        this.assocTopicId = 0;
      }
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`[AiVoicePage] reload failed: ${err.message}`);
    }
  }

  private containsProject(id: number): boolean {
    for (const p of this.projects) {
      if (p.id === id) {
        return true;
      }
    }
    return false;
  }

  private containsTopic(id: number): boolean {
    for (const t of this.topics) {
      if (t.id === id) {
        return true;
      }
    }
    return false;
  }

  private ensureLoggedIn(): boolean {
    if (ApiClient.isLoggedIn()) {
      this.loggedIn = true;
      return true;
    }
    promptAction.showToast({ message: '请先登录后再保存到 AI 工作台' });
    return false;
  }

  private goLogin(): void {
    router.pushUrl({ url: 'pages/LoginPage' });
  }

  private pickProject(id: number): void {
    const target: number = this.assocProjectId === id ? 0 : id;
    this.assocProjectId = target;
    if (target !== 0) {
      for (const t of this.topics) {
        if (t.id === this.assocTopicId && t.projectId !== null && t.projectId !== undefined
          && t.projectId !== target) {
          this.assocTopicId = 0;
          break;
        }
      }
    }
  }

  private pickTopic(id: number): void {
    const target: number = this.assocTopicId === id ? 0 : id;
    this.assocTopicId = target;
    if (target !== 0) {
      for (const t of this.topics) {
        if (t.id === target) {
          if (t.projectId !== null && t.projectId !== undefined) {
            this.assocProjectId = t.projectId;
          }
          break;
        }
      }
    }
  }

  private openCatalog(): void {
    if (!this.ensureLoggedIn()) {
      return;
    }
    router.pushUrl({ url: 'pages/AiCatalogPage' });
  }

  private voiceButtonLabel(): string {
    if (this.recording && !this.recognizing) {
      return `■ 停止并转文字（${WorkspaceFiles.durationLabel(this.voiceElapsed)}）`;
    }
    if (this.recognizing) {
      return '正在生成文字…';
    }
    return '🎙 开始语音拾取';
  }

  private async toggleVoice(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    await VoiceSession.toggle(this.ctx);
  }

  private async saveVoice(analyze: boolean): Promise<void> {
    if (this.submitting) {
      return;
    }
    if (!this.ensureLoggedIn()) {
      return;
    }
    const content: string = this.voiceText.trim();
    if (content.length < 2) {
      promptAction.showToast({ message: '请先说话或输入要记录的内容' });
      return;
    }
    this.submitting = true;
    try {
      const note: WorkspaceNote = await ApiClient.createWorkspaceNote({
        content: content,
        noteType: this.noteType,
        projectId: this.assocProjectId > 0 ? this.assocProjectId : null,
        topicId: this.assocTopicId > 0 ? this.assocTopicId : null,
        source: 'voice',
        analyze: analyze
      });
      this.voiceText = '';
      VoiceSession.clearFeedback();
      promptAction.showToast({ message: analyze ? '已保存并完成 AI 分析' : '已记录到工作台' });
      if (analyze) {
        router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: note.id } });
      }
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '保存失败，请稍后重试' });
    } finally {
      this.submitting = false;
    }
  }

  @Builder
  RecordingBanner() {
    Column({ space: 5 }) {
      Row({ space: 7 }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 16, height: 16 })
            .fill('#F3C9C2')
          Circle({ width: 8, height: 8 })
            .fill(C_DANGER)
        }
        .width(16)
        .height(16)

        Text('正在持续语音拾取')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_DANGER)
        Blank()
        Text(WorkspaceFiles.durationLabel(this.voiceElapsed))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_DANGER)
      }
      .width('100%')

      Text('短暂停顿不会结束；返回工作台或屏幕熄灭后仍会继续拾取，锁屏与通知栏会显示「慧英语正在语音拾取」及持续时长。点击「停止并转文字」才会结束。')
        .fontSize(11)
        .fontColor('#8A4B3E')
        .lineHeight(17)
        .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(C_DANGER_SOFT)
    .borderRadius(12)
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
          Text('语音拾取')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.recording && !this.recognizing) {
            Row({ space: 5 }) {
              Circle({ width: 8, height: 8 })
                .fill(C_DANGER)
              Text(`持续拾取 ${WorkspaceFiles.durationLabel(this.voiceElapsed)}`)
                .fontSize(12)
                .fontColor(C_DANGER)
            }
          } else if (this.recognizing) {
            Text('正在生成文字…')
              .fontSize(12)
              .fontColor(C_AMBER)
          }
        }
        .width('100%')

        if (!this.loggedIn) {
          Row({ space: 8 }) {
            Text('未登录：可拾取与编辑文字，保存记录需先登录')
              .fontSize(12)
              .fontColor('#8A4B3E')
              .layoutWeight(1)
            Text('去登录')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_AMBER)
              .padding({ left: 8, right: 4, top: 4, bottom: 4 })
              .onClick(() => {
                this.goLogin();
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(12)
        }

        Column({ space: 10 }) {
          TextArea({
            text: this.voiceText,
            placeholder: '识别结果会显示在这里，可直接修改；也可以不录音，直接输入要记录的话…'
          })
            .height(110)
            .width('100%')
            .maxLength(60000)
            .fontSize(14)
            .fontColor(C_INK)
            .placeholderColor(C_HINT)
            .backgroundColor(C_INPUT)
            .borderRadius(12)
            .padding(10)
            .onChange((value: string) => {
              this.voiceText = value;
            })

          if (this.voiceError.length > 0) {
            Text(this.voiceError)
              .fontSize(12)
              .fontColor(C_DANGER)
              .lineHeight(18)
              .width('100%')
          }

          Button(this.voiceButtonLabel())
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(this.recording && !this.recognizing ? C_DANGER
              : (this.recognizing ? '#C9D3CF' : C_PRIMARY))
            .borderRadius(14)
            .enabled(!this.recognizing)
            .onClick(() => {
              this.toggleVoice();
            })

          if (this.recording && !this.recognizing) {
            this.RecordingBanner()
          }

          if (this.voiceNotice.length > 0) {
            Text(this.voiceNotice)
              .fontSize(11)
              .fontColor(C_AMBER)
              .lineHeight(17)
              .width('100%')
          }

          Text('记录类型')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_SUB)
            .width('100%')

          Row({ space: 8 }) {
            Row() {
              Text('日常事务')
                .layoutWeight(1)
                .fontSize(12)
                .fontWeight(this.noteType === 'daily_task' ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.noteType === 'daily_task' ? '#FFFFFF' : C_PRIMARY)
                .maxLines(1)
                .textAlign(TextAlign.Center)
            }
            .layoutWeight(1)
            .height(36)
            .padding({ left: 6, right: 6 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.noteType === 'daily_task' ? C_PRIMARY : C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              this.noteType = 'daily_task';
            })
            Row() {
              Text('项目想法')
                .layoutWeight(1)
                .fontSize(12)
                .fontWeight(this.noteType === 'project_idea' ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.noteType === 'project_idea' ? '#FFFFFF' : C_PRIMARY)
                .maxLines(1)
                .textAlign(TextAlign.Center)
            }
            .layoutWeight(1)
            .height(36)
            .padding({ left: 6, right: 6 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.noteType === 'project_idea' ? C_PRIMARY : C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              this.noteType = 'project_idea';
            })
            Row() {
              Text('事项')
                .layoutWeight(1)
                .fontSize(12)
                .fontWeight(this.noteType === 'item' ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.noteType === 'item' ? '#FFFFFF' : C_PRIMARY)
                .maxLines(1)
                .textAlign(TextAlign.Center)
            }
            .layoutWeight(1)
            .height(36)
            .padding({ left: 6, right: 6 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.noteType === 'item' ? C_PRIMARY : C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              this.noteType = 'item';
            })
          }
          .width('100%')

          WorkspaceAssociationPicker({
            projects: this.projects,
            topics: this.topics,
            assocProjectId: this.assocProjectId,
            assocTopicId: this.assocTopicId,
            onPickProject: (id: number): void => {
              this.pickProject(id);
            },
            onPickTopic: (id: number): void => {
              this.pickTopic(id);
            },
            onManage: (): void => {
              this.openCatalog();
            }
          })

          Row({ space: 8 }) {
            Button(this.submitting ? '处理中…' : '仅保存记录')
              .layoutWeight(1)
              .height(40)
              .fontSize(13)
              .fontColor(C_PRIMARY)
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(12)
              .enabled(!this.submitting)
              .onClick(() => {
                this.saveVoice(false);
              })
            Button(this.submitting ? 'AI 分析中…' : 'AI 分析并保存')
              .layoutWeight(1)
              .height(40)
              .fontSize(13)
              .fontColor('#FFFFFF')
              .backgroundColor(this.submitting ? '#C9D3CF' : C_PRIMARY)
              .borderRadius(12)
              .enabled(!this.submitting)
              .onClick(() => {
                this.saveVoice(true);
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(18)
        .border({ width: 1, color: C_LINE })

        Text('')
          .height(10)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }
}
