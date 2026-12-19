import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  WorkspaceAnalysis,
  WorkspaceAnalyzeResult,
  WorkspaceAppendResult,
  WorkspaceExportFile,
  WorkspaceNote,
  WorkspaceTopic,
  WorkspaceTopicDetail
} from '../core/http/ApiClient';
import { VoiceRecognizer } from '../core/speech/VoiceRecognizer';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';
import { AiAnalysisCard } from '../components/AiAnalysisCard';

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

interface AiTopicParams {
  topicId?: number;
}

/**
 * AI 主题详情页：围绕指定主题持续追加语音 / 文字内容，查看主题内全部记录，
 * 对整主题做整理重点、重点摘要或深度分析，并导出 Markdown / Word / Excel。
 */
@Entry
@Component
struct AiTopicPage {
  @State topicId: number = 0;
  @State topic: WorkspaceTopic | null = null;
  @State notes: WorkspaceNote[] = [];
  @State loading: boolean = true;
  @State error: string = '';

  @State appendText: string = '';
  @State recording: boolean = false;
  @State recognizing: boolean = false;
  @State voiceElapsed: number = 0;
  @State voiceError: string = '';
  @State voiceNotice: string = '';
  @State appending: boolean = false;

  @State analyzing: boolean = false;
  @State analyzingMode: string = '';
  @State exporting: boolean = false;
  @State confirmDelete: boolean = false;

  private ctx: common.UIAbilityContext | null = null;
  private voiceBase: string = '';
  private voiceCaptured: boolean = false;
  private ownedVoice: boolean = false;
  private elapsedTimer: number = -1;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    const params: AiTopicParams | undefined = router.getParams() as AiTopicParams | undefined;
    if (params !== undefined && params !== null && params.topicId !== undefined && params.topicId !== null) {
      this.topicId = params.topicId;
    }
  }

  onPageShow(): void {
    // 首次进入显示加载态；从记录详情返回时静默刷新，避免整页闪烁
    if (this.topic !== null) {
      this.loadTopic(true);
    } else {
      this.loadTopic(false);
    }
    this.syncOwnedVoice();
  }

  aboutToDisappear(): void {
    this.stopElapsedTimer();
    if (this.ownedVoice && VoiceRecognizer.isRunning()) {
      VoiceRecognizer.cancel();
    }
  }

  /** 拾取进行中拦截返回，确保只有用户手动点击「停止并转文字」才结束 */
  onBackPress(): boolean {
    if (this.recording || this.recognizing) {
      promptAction.showToast({ message: '正在语音拾取，请先点击「停止并转文字」' });
      return true;
    }
    return false;
  }

  /** 从后台 / 息屏返回时恢复本页发起的拾取状态与计时 */
  private syncOwnedVoice(): void {
    if (!this.ownedVoice) {
      return;
    }
    if (VoiceRecognizer.isRunning() && !VoiceRecognizer.isStopping()) {
      this.recording = true;
      this.recognizing = false;
      this.voiceElapsed = VoiceRecognizer.activeSeconds();
      this.startElapsedTimer();
    } else if (!VoiceRecognizer.isRunning() && this.recording) {
      this.recording = false;
      this.recognizing = false;
      this.ownedVoice = false;
      this.stopElapsedTimer();
    }
  }

  private async loadTopic(silent: boolean): Promise<void> {
    if (this.topicId <= 0) {
      this.loading = false;
      this.error = '缺少主题编号';
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.loading = false;
      this.error = '请先登录后查看主题';
      return;
    }
    if (!silent) {
      this.loading = true;
    }
    this.error = '';
    try {
      const detail: WorkspaceTopicDetail = await ApiClient.getWorkspaceTopic(this.topicId);
      this.topic = detail.topic;
      this.notes = detail.notes !== undefined && detail.notes !== null ? detail.notes : [];
    } catch (e) {
      const err: Error = e as Error;
      const msg: string = err.message.length > 0 ? err.message : '加载主题失败';
      if (silent) {
        promptAction.showToast({ message: msg });
      } else {
        this.error = msg;
      }
    } finally {
      this.loading = false;
    }
  }

  // ------------------------------------------------------------ 语音拾取

  private voiceButtonLabel(): string {
    if (this.recording && !this.recognizing) {
      return `■ 停止并转文字（${WorkspaceFiles.durationLabel(this.voiceElapsed)}）`;
    }
    if (this.recognizing) {
      return '正在生成文字…';
    }
    return '🎙 语音拾取，追加到主题';
  }

  private async toggleVoice(): Promise<void> {
    if (this.recording && !this.recognizing) {
      this.recognizing = true;
      this.stopElapsedTimer();
      VoiceRecognizer.stop();
      return;
    }
    if (this.recognizing) {
      return;
    }
    await this.startVoice();
  }

  private startElapsedTimer(): void {
    this.stopElapsedTimer();
    this.voiceElapsed = VoiceRecognizer.activeSeconds();
    this.elapsedTimer = setInterval((): void => {
      this.voiceElapsed = VoiceRecognizer.activeSeconds();
    }, 1000);
  }

  private stopElapsedTimer(): void {
    if (this.elapsedTimer >= 0) {
      clearInterval(this.elapsedTimer);
      this.elapsedTimer = -1;
    }
  }

  private async startVoice(): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.ctx;
    if (ctx === null) {
      return;
    }
    const granted: boolean = await VoiceRecognizer.ensureMicrophonePermission(ctx);
    if (!granted) {
      this.voiceError = '未获得麦克风权限：请在系统设置中允许“慧英语”使用麦克风，或直接输入文字';
      return;
    }
    this.voiceError = '';
    this.voiceNotice = '';
    this.voiceBase = this.appendText.length > 0 && !this.appendText.endsWith('\n')
      ? this.appendText + '\n'
      : this.appendText;
    this.voiceElapsed = 0;
    this.ownedVoice = true;
    this.recording = true;
    this.recognizing = false;
    try {
      await VoiceRecognizer.start({
        onPartial: (text: string): void => {
          this.appendText = this.voiceBase + text;
        },
        onFinal: (text: string): void => {
          if (text.length > 0) {
            this.appendText = this.voiceBase + text;
            this.voiceCaptured = true;
          }
          this.recording = false;
          this.recognizing = false;
          this.ownedVoice = false;
          this.stopElapsedTimer();
        },
        onError: (message: string): void => {
          this.recording = false;
          this.recognizing = false;
          this.ownedVoice = false;
          this.stopElapsedTimer();
          this.voiceError = message;
        },
        onNotice: (message: string): void => {
          this.voiceNotice = message;
        }
      }, ctx);
      if (VoiceRecognizer.isRunning() && !VoiceRecognizer.isStopping()) {
        this.startElapsedTimer();
      }
    } catch (e) {
      const err: Error = e as Error;
      this.recording = false;
      this.recognizing = false;
      this.ownedVoice = false;
      this.stopElapsedTimer();
      this.voiceError = err.message.length > 0 ? err.message : '语音识别启动失败，请直接输入文字';
    }
  }

  // ------------------------------------------------------------ 追加与分析

  private async appendContent(analyze: boolean): Promise<void> {
    if (this.appending) {
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      promptAction.showToast({ message: '请先登录后再追加内容' });
      return;
    }
    const content: string = this.appendText.trim();
    if (content.length < 1) {
      promptAction.showToast({ message: '请先说话或输入要追加的内容' });
      return;
    }
    this.appending = true;
    try {
      const result: WorkspaceAppendResult = await ApiClient.appendWorkspaceTopic(this.topicId, {
        content: content,
        source: this.voiceCaptured ? 'voice' : 'text',
        analyze: analyze
      });
      this.appendText = '';
      this.voiceBase = '';
      this.voiceCaptured = false;
      this.voiceError = '';
      if (result.topic !== undefined && result.topic !== null) {
        this.topic = result.topic;
      }
      await this.loadTopic(true);
      promptAction.showToast({ message: analyze ? '已追加并完成主题 AI 分析' : '已追加到主题' });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '追加失败，请稍后重试' });
    } finally {
      this.appending = false;
    }
  }

  private async analyzeTopic(mode: string): Promise<void> {
    if (this.analyzing) {
      return;
    }
    this.analyzing = true;
    this.analyzingMode = mode;
    try {
      const result: WorkspaceAnalyzeResult = await ApiClient.analyzeWorkspaceTopic(this.topicId, mode);
      if (result.topic !== undefined && result.topic !== null) {
        this.topic = result.topic;
      } else {
        await this.loadTopic(true);
      }
      promptAction.showToast({ message: `主题${WorkspaceFiles.modeLabel(mode)}完成` });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '主题分析失败，请稍后重试' });
    } finally {
      this.analyzing = false;
      this.analyzingMode = '';
    }
  }

  private async exportTopic(format: string): Promise<void> {
    if (this.exporting || this.topic === null || this.ctx === null) {
      return;
    }
    this.exporting = true;
    try {
      const file: WorkspaceExportFile = await ApiClient.exportWorkspace('topic', this.topicId, format);
      const fileName: string = WorkspaceFiles.safeFileName(`主题-${this.topic.name}`, format);
      await WorkspaceFiles.saveBinary(this.ctx, fileName, file.data);
      promptAction.showToast({ message: `已导出：${fileName}` });
    } catch (e) {
      const err: Error = e as Error;
      const msg: string = err.message.length > 0 ? err.message : '导出失败，请稍后重试';
      const lower: string = msg.toLowerCase();
      if (lower.indexOf('cancel') < 0 && msg.indexOf('取消') < 0) {
        promptAction.showToast({ message: msg });
      }
    } finally {
      this.exporting = false;
    }
  }

  private async deleteTopic(): Promise<void> {
    try {
      await ApiClient.deleteWorkspaceTopic(this.topicId);
      promptAction.showToast({ message: '主题已删除，记录仍保留在工作台' });
      router.back();
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '删除主题失败，请稍后重试' });
    }
  }

  // ------------------------------------------------------------ 辅助

  private actionLabel(mode: string, label: string): string {
    if (this.analyzing && this.analyzingMode === mode) {
      return '处理中…';
    }
    return label;
  }

  private topicAnalysis(): WorkspaceAnalysis | null {
    if (this.topic === null || this.topic.analysis === undefined || this.topic.analysis === null) {
      return null;
    }
    return this.topic.analysis;
  }

  private topicName(): string {
    return this.topic !== null ? this.topic.name : '';
  }

  private topicDescription(): string {
    if (this.topic === null || this.topic.description === undefined) {
      return '';
    }
    return this.topic.description;
  }

  private topicProjectName(): string {
    if (this.topic === null || this.topic.projectName === undefined || this.topic.projectName === null) {
      return '';
    }
    return this.topic.projectName;
  }

  private topicNoteCount(): number {
    return this.topic !== null ? this.topic.noteCount : 0;
  }

  private topicUpdatedAt(): string {
    if (this.topic === null || this.topic.updatedAt === undefined) {
      return '';
    }
    return this.topic.updatedAt;
  }

  private topicAnalyzed(): boolean {
    return this.topicAnalysis() !== null;
  }

  private openNote(id: number): void {
    router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: id } });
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
          Text('主题详情')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.topic !== null) {
            Text('删除主题')
              .fontSize(13)
              .fontColor(C_DANGER)
              .padding({ left: 8, right: 4, top: 6, bottom: 6 })
              .onClick(() => {
                this.confirmDelete = true;
              })
          }
        }
        .width('100%')
        .padding({ top: 10 })

        if (this.loading && this.topic === null) {
          Text('正在加载主题…')
            .fontSize(13)
            .fontColor(C_SUB)
            .width('100%')
            .padding(16)
        } else if (this.error.length > 0 && this.topic === null) {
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
                this.loadTopic(false);
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        } else if (this.topic !== null) {
          this.TopicCard()
          this.AppendCard()
          this.TopicAnalysisCard()
          if (this.topicAnalysis() !== null) {
            AiAnalysisCard({ analysis: this.topicAnalysis(), showTitle: true })
          } else {
            Text(this.notes.length === 0
              ? '主题下还没有记录。先追加一条内容，再点击「深度分析」，AI 会梳理重点、补充增强并给出结论与可执行方案。'
              : '还没有主题分析结果。点击上方「整理重点」「重点摘要」或「深度分析」，AI 会把主题内所有记录串起来推理，并输出结论与可执行方案。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
              .width('100%')
              .padding(12)
              .backgroundColor('#FBF8F1')
              .borderRadius(12)
          }
          this.NotesCard()
          this.ExportCard()

          if (this.confirmDelete) {
            Row({ space: 8 }) {
              Text('确认删除这个主题？主题下的记录会保留在工作台，不再归入本主题。')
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
              Button('确认删除')
                .height(34)
                .fontSize(12)
                .fontColor('#FFFFFF')
                .backgroundColor(C_DANGER)
                .borderRadius(10)
                .onClick(() => {
                  this.deleteTopic();
                })
            }
            .width('100%')
            .padding(12)
            .backgroundColor(C_DANGER_SOFT)
            .borderRadius(12)
          }

          Text('AI 生成内容仅供参考，请结合实际情况判断与核对。')
            .fontSize(11)
            .fontColor(C_HINT)
            .width('100%')
            .padding({ bottom: 20 })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }

  @Builder
  TopicCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('主题')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_AMBER)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(9)
        if (this.topicProjectName().length > 0) {
          Text(`项目：${this.topicProjectName()}`)
            .fontSize(11)
            .fontColor(C_SUB)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 150 })
        }
        Blank()
        Text(this.topicAnalyzed() ? '已分析' : '待分析')
          .fontSize(11)
          .fontColor(this.topicAnalyzed() ? C_PRIMARY : C_AMBER)
      }
      .width('100%')

      Text(this.topicName())
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .lineHeight(29)
        .width('100%')

      if (this.topicDescription().length > 0) {
        Text(this.topicDescription())
          .fontSize(13)
          .fontColor(C_SUB)
          .lineHeight(20)
          .width('100%')
      }

      Row({ space: 10 }) {
        Text(`${this.topicNoteCount()} 条记录`)
          .fontSize(11)
          .fontColor(C_PRIMARY)
        Text(`更新于 ${WorkspaceFiles.shortTime(this.topicUpdatedAt())}`)
          .fontSize(11)
          .fontColor(C_HINT)
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  AppendCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('围绕主题追加内容')
          .fontSize(15)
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

      Text('每次追加都会归入本主题，并在主题分析时作为上下文一起参考。')
        .fontSize(11)
        .fontColor(C_HINT)
        .lineHeight(17)
        .width('100%')

      TextArea({
        text: this.appendText,
        placeholder: '说一句或写下新的进展、想法、待办、资料片段…'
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
          this.appendText = value;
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
        .height(42)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .backgroundColor(this.recording && !this.recognizing ? C_DANGER
          : (this.recognizing ? '#C9D3CF' : C_PRIMARY))
        .borderRadius(13)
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

      Row({ space: 8 }) {
        Button(this.appending ? '处理中…' : '仅追加保存')
          .layoutWeight(1)
          .height(40)
          .fontSize(13)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .enabled(!this.appending)
          .onClick(() => {
            this.appendContent(false);
          })
        Button(this.appending ? 'AI 分析中…' : '追加并 AI 分析主题')
          .layoutWeight(1.4)
          .height(40)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(this.appending ? '#C9D3CF' : C_PRIMARY)
          .borderRadius(12)
          .enabled(!this.appending)
          .onClick(() => {
            this.appendContent(true);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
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

      Text('短暂停顿不会结束；屏幕熄灭后仍会继续拾取，锁屏与通知栏会显示「慧英语正在语音拾取」及持续时长。回到应用点击「停止并转文字」才会结束。')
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

  @Builder
  TopicAnalysisCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('主题 AI 分析')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('围绕主题汇总全部记录')
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')

      Row({ space: 8 }) {
        Button(this.actionLabel('organize', '整理重点'))
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .enabled(!this.analyzing)
          .onClick(() => {
            this.analyzeTopic('organize');
          })
        Button(this.actionLabel('summary', '重点摘要'))
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_AMBER)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(12)
          .enabled(!this.analyzing)
          .onClick(() => {
            this.analyzeTopic('summary');
          })
        Button(this.actionLabel('deep', '深度分析'))
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor('#FFFFFF')
          .backgroundColor(this.analyzing ? '#C9D3CF' : C_PRIMARY)
          .borderRadius(12)
          .enabled(!this.analyzing)
          .onClick(() => {
            this.analyzeTopic('deep');
          })
      }
      .width('100%')

      if (this.analyzing) {
        Text('AI 正在阅读主题说明与全部记录，并结合项目上下文推理，请稍候…')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  NotesCard() {
    Column({ space: 10 }) {
      Row() {
        Text('主题内记录')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(`${this.notes.length} 条 · 点开可单独分析`)
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')

      if (this.notes.length === 0) {
        Text('还没有追加内容。用上方语音或文字记录第一条进展，后续追加的内容都会汇总到这里。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      } else {
        ForEach(this.notes, (note: WorkspaceNote) => {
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
              if (note.analysis !== undefined && note.analysis !== null) {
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
              Blank()
              Text(WorkspaceFiles.shortTime(note.createdAt))
                .fontSize(10)
                .fontColor(C_HINT)
              Text('›')
                .fontSize(16)
                .fontColor(C_SUB)
            }
            .width('100%')
          }
          .width('100%')
          .padding(11)
          .backgroundColor('#FBF8F1')
          .borderRadius(13)
          .onClick(() => {
            this.openNote(note.id);
          })
        }, (note: WorkspaceNote) => `${note.id}_${note.analyzedAt}_${note.updatedAt}`)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  ExportCard() {
    Column({ space: 10 }) {
      Row() {
        Text('导出主题')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        if (this.exporting) {
          Text('导出中…')
            .fontSize(11)
            .fontColor(C_AMBER)
        }
      }
      .width('100%')

      Row({ space: 8 }) {
        Button('Markdown')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_INK)
          .backgroundColor('#F1ECE1')
          .borderRadius(12)
          .enabled(!this.exporting)
          .onClick(() => {
            this.exportTopic('md');
          })
        Button('Word')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_INK)
          .backgroundColor('#F1ECE1')
          .borderRadius(12)
          .enabled(!this.exporting)
          .onClick(() => {
            this.exportTopic('docx');
          })
        Button('Excel')
          .layoutWeight(1)
          .height(38)
          .fontSize(12)
          .fontColor(C_INK)
          .backgroundColor('#F1ECE1')
          .borderRadius(12)
          .enabled(!this.exporting)
          .onClick(() => {
            this.exportTopic('xlsx');
          })
      }
      .width('100%')

      Text('导出内容包含主题说明、主题 AI 分析、全部追加记录及其可执行方案。')
        .fontSize(11)
        .fontColor(C_HINT)
        .lineHeight(17)
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }
}
