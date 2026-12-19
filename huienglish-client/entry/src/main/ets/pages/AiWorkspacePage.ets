import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  WorkspaceNote,
  WorkspaceOverview,
  WorkspaceProject,
  WorkspaceTopic
} from '../core/http/ApiClient';
import { VoiceRecognizer } from '../core/speech/VoiceRecognizer';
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

/**
 * 底部「AI」菜单的工作台视图：
 * 语音拾取转文字 → 记录为日常事务 / 项目想法 / 事项；新建项目与主题；长文本与文件分析入口；最近记录。
 */
@Component
export struct AiWorkspaceView {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop @Watch('onRefreshSignal') refreshTick: number = 0;
  @State loggedIn: boolean = false;
  @State loading: boolean = false;
  @State error: string = '';
  @State projects: WorkspaceProject[] = [];
  @State topics: WorkspaceTopic[] = [];
  @State notes: WorkspaceNote[] = [];

  @State assocProjectId: number = 0;
  @State assocTopicId: number = 0;

  @State recording: boolean = false;
  @State recognizing: boolean = false;
  @State voiceElapsed: number = 0;
  @State voiceText: string = '';
  @State voiceError: string = '';
  @State voiceNotice: string = '';
  @State noteType: string = 'daily_task';
  @State submitting: boolean = false;

  @State showProjectForm: boolean = false;
  @State projectName: string = '';
  @State projectDesc: string = '';
  @State showTopicForm: boolean = false;
  @State topicName: string = '';
  @State topicDesc: string = '';

  @State longText: string = '';
  @State analyzingText: boolean = false;
  @State analyzingFile: boolean = false;
  @State fileHint: string = '';

  private ctx: common.UIAbilityContext | null = null;
  private elapsedTimer: number = -1;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.reload();
  }

  aboutToDisappear(): void {
    this.stopElapsedTimer();
  }

  onActiveChanged(): void {
    if (this.active) {
      this.reload();
      this.syncVoiceState();
    }
  }

  onRefreshSignal(): void {
    if (this.active) {
      this.reload();
      this.syncVoiceState();
    }
  }

  /** 从后台 / 息屏返回或页面重建时，恢复正在进行的语音拾取状态与计时 */
  private syncVoiceState(): void {
    if (VoiceRecognizer.isRunning() && !VoiceRecognizer.isStopping()) {
      if (!this.recording) {
        this.recording = true;
        this.recognizing = false;
      }
      this.voiceElapsed = VoiceRecognizer.activeSeconds();
      this.startElapsedTimer();
    } else if (!VoiceRecognizer.isRunning() && this.recording) {
      this.recording = false;
      this.recognizing = false;
      this.stopElapsedTimer();
    }
  }

  private async reload(): Promise<void> {
    const logged: boolean = ApiClient.isLoggedIn();
    this.loggedIn = logged;
    if (!logged) {
      this.projects = [];
      this.topics = [];
      this.notes = [];
      this.error = '';
      return;
    }
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.error = '';
    try {
      const data: WorkspaceOverview = await ApiClient.workspaceOverview();
      this.projects = data.projects !== undefined && data.projects !== null ? data.projects : [];
      this.topics = data.topics !== undefined && data.topics !== null ? data.topics : [];
      this.notes = data.notes !== undefined && data.notes !== null ? data.notes : [];
      if (this.assocProjectId !== 0 && !this.containsProject(this.assocProjectId)) {
        this.assocProjectId = 0;
      }
      if (this.assocTopicId !== 0 && !this.containsTopic(this.assocTopicId)) {
        this.assocTopicId = 0;
      }
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载工作台失败';
    } finally {
      this.loading = false;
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
    promptAction.showToast({ message: '请先登录后再使用 AI 工作台' });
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

  private selectableTopics(): WorkspaceTopic[] {
    if (this.assocProjectId === 0) {
      return this.topics;
    }
    const list: WorkspaceTopic[] = [];
    for (const t of this.topics) {
      if (t.projectId === this.assocProjectId) {
        list.push(t);
      }
    }
    return list;
  }

  private displayTopics(): WorkspaceTopic[] {
    if (this.assocProjectId === 0) {
      return this.topics;
    }
    const list: WorkspaceTopic[] = [];
    for (const t of this.topics) {
      if (t.projectId === this.assocProjectId || t.projectId === null || t.projectId === undefined) {
        list.push(t);
      }
    }
    return list;
  }

  private currentProjectLabel(): string {
    for (const p of this.projects) {
      if (p.id === this.assocProjectId) {
        return p.name;
      }
    }
    return '未关联项目';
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
    this.voiceText = '';
    this.voiceElapsed = 0;
    this.recording = true;
    this.recognizing = false;
    try {
      await VoiceRecognizer.start({
        onPartial: (text: string): void => {
          this.voiceText = text;
        },
        onFinal: (text: string): void => {
          this.voiceText = text;
          this.recording = false;
          this.recognizing = false;
          this.stopElapsedTimer();
        },
        onError: (message: string): void => {
          this.recording = false;
          this.recognizing = false;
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
      this.stopElapsedTimer();
      this.voiceError = err.message.length > 0 ? err.message : '语音识别启动失败，请直接输入文字';
    }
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
      this.voiceError = '';
      await this.reload();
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

  private async createProject(): Promise<void> {
    if (!this.ensureLoggedIn()) {
      return;
    }
    const name: string = this.projectName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请输入项目名称' });
      return;
    }
    try {
      const project: WorkspaceProject = await ApiClient.createWorkspaceProject({
        name: name,
        description: this.projectDesc.trim(),
        color: '#1F6F5C'
      });
      this.projectName = '';
      this.projectDesc = '';
      this.showProjectForm = false;
      this.assocProjectId = project.id;
      await this.reload();
      promptAction.showToast({ message: '项目已创建' });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '创建项目失败' });
    }
  }

  private async createTopic(): Promise<void> {
    if (!this.ensureLoggedIn()) {
      return;
    }
    const name: string = this.topicName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请输入主题名称' });
      return;
    }
    try {
      const topic: WorkspaceTopic = await ApiClient.createWorkspaceTopic({
        name: name,
        description: this.topicDesc.trim(),
        projectId: this.assocProjectId > 0 ? this.assocProjectId : null
      });
      this.topicName = '';
      this.topicDesc = '';
      this.showTopicForm = false;
      this.assocTopicId = topic.id;
      await this.reload();
      promptAction.showToast({ message: '主题已创建，可继续追加内容' });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '创建主题失败' });
    }
  }

  private async submitLongText(): Promise<void> {
    if (this.analyzingText) {
      return;
    }
    if (!this.ensureLoggedIn()) {
      return;
    }
    const content: string = this.longText.trim();
    if (content.length < 8) {
      promptAction.showToast({ message: '请粘贴至少 8 个字符的长文本' });
      return;
    }
    this.analyzingText = true;
    try {
      const note: WorkspaceNote = await ApiClient.createWorkspaceNote({
        content: content,
        noteType: 'item',
        projectId: this.assocProjectId > 0 ? this.assocProjectId : null,
        topicId: this.assocTopicId > 0 ? this.assocTopicId : null,
        source: 'text',
        analyze: true
      });
      this.longText = '';
      await this.reload();
      promptAction.showToast({ message: '长文本已整理并完成分析' });
      router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: note.id } });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '文本分析失败，请稍后重试' });
    } finally {
      this.analyzingText = false;
    }
  }

  private async submitFile(): Promise<void> {
    if (this.analyzingFile) {
      return;
    }
    if (!this.ensureLoggedIn()) {
      return;
    }
    if (this.ctx === null) {
      return;
    }
    this.analyzingFile = true;
    this.fileHint = '';
    try {
      const picked = await WorkspaceFiles.pickDocumentAsBase64(this.ctx);
      if (picked === null) {
        return;
      }
      this.fileHint = `正在解析并分析：${picked.fileName}`;
      const note: WorkspaceNote = await ApiClient.analyzeWorkspaceFile({
        fileName: picked.fileName,
        contentBase64: picked.base64,
        projectId: this.assocProjectId > 0 ? this.assocProjectId : null,
        topicId: this.assocTopicId > 0 ? this.assocTopicId : null,
        noteType: 'file',
        mode: 'deep'
      });
      this.fileHint = '';
      await this.reload();
      promptAction.showToast({ message: '文件内容已整理并完成分析' });
      router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: note.id } });
    } catch (e) {
      const err: Error = e as Error;
      this.fileHint = '';
      const msg: string = err.message.length > 0 ? err.message : '文件分析失败，请稍后重试';
      const lower: string = msg.toLowerCase();
      if (lower.indexOf('cancel') < 0 && msg.indexOf('取消') < 0) {
        promptAction.showToast({ message: msg });
      }
    } finally {
      this.analyzingFile = false;
    }
  }

  private openNote(id: number): void {
    router.pushUrl({ url: 'pages/AiNotePage', params: { noteId: id } });
  }

  private openTopic(id: number): void {
    router.pushUrl({ url: 'pages/AiTopicPage', params: { topicId: id } });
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
        this.Composer()
        this.MeetingCard()
        this.ProjectTopicCard()
        this.TextFileCard()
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
  MeetingCard() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('会议录音与转写总结')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Text('录制或上传会议音频 → 带时间戳原文 · 区分说话人 · 归纳总结')
            .fontSize(12)
            .fontColor(C_SUB)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('进入 ›')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(C_PRIMARY)
          .borderRadius(12)
      }
      .width('100%')

      Text('可人工确认或改选说话人姓名、维护人员库与备注别名并保存声学特征，后续会议自动匹配；音频存入阿里云 OSS，纪要可导出 Markdown / Word / Excel。')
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
    .border({ width: 1, color: C_PRIMARY })
    .onClick(() => {
      if (!this.ensureLoggedIn()) {
        return;
      }
      router.pushUrl({ url: 'pages/MeetingListPage' });
    })
  }

  @Builder
  Header() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text('AI 工作台')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Text('说一句就记下 · 项目 · 主题 · 长文与文件分析')
          .fontSize(12)
          .fontColor(C_SUB)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.loggedIn) {
        Text(this.loading ? '刷新中' : '刷新')
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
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
      Text('登录后把语音与文件记录同步到云端')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_INK)
        .width('100%')
      Text('可先体验语音拾取和转文字；保存、AI 分析、主题追加与导出需要登录账号。')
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
  Composer() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('语音拾取 · 转文字')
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

      TextArea({
        text: this.voiceText,
        placeholder: '识别结果会显示在这里，可直接修改；也可以不录音，直接输入要记录的话…'
      })
        .height(96)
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

      this.AssociationPicker()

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
  AssociationPicker() {
    Column({ space: 6 }) {
      Row() {
        Text('关联项目')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_SUB)
        Blank()
        Text('点选后可把记录归入项目 / 主题')
          .fontSize(10)
          .fontColor(C_HINT)
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        Row() {
          Text('不关联')
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(this.assocProjectId === 0 ? '#FFFFFF' : C_PRIMARY)
            .maxLines(1)
            .textAlign(TextAlign.Center)
        }
        .width('31.5%')
        .height(34)
        .padding({ left: 6, right: 6 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.assocProjectId === 0 ? C_PRIMARY : C_PRIMARY_SOFT)
        .borderRadius(12)
        .margin({ right: 4, bottom: 8 })
        .onClick(() => {
          this.pickProject(0);
        })
        ForEach(this.projects, (project: WorkspaceProject) => {
          Row() {
            Text(project.name)
              .layoutWeight(1)
              .fontSize(12)
              .fontColor(this.assocProjectId === project.id ? '#FFFFFF' : C_INK)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
          .width('31.5%')
          .height(34)
          .padding({ left: 6, right: 6 })
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.assocProjectId === project.id ? C_PRIMARY : '#F1ECE1')
          .borderRadius(12)
          .margin({ right: 4, bottom: 8 })
          .onClick(() => {
            this.pickProject(project.id);
          })
        }, (project: WorkspaceProject) => `${project.id}_${this.assocProjectId}`)
      }
      .width('100%')

      Row() {
        Text('关联主题')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_SUB)
        Blank()
        Text(this.displayTopics().length === 0 ? '还没有主题，可在下方新建' : '记录会追加到所选主题')
          .fontSize(10)
          .fontColor(C_HINT)
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        Row() {
          Text('不关联')
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(this.assocTopicId === 0 ? '#FFFFFF' : C_AMBER)
            .maxLines(1)
            .textAlign(TextAlign.Center)
        }
        .width('31.5%')
        .height(34)
        .padding({ left: 6, right: 6 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.assocTopicId === 0 ? C_AMBER : C_AMBER_SOFT)
        .borderRadius(12)
        .margin({ right: 4, bottom: 8 })
        .onClick(() => {
          this.pickTopic(0);
        })
        ForEach(this.selectableTopics(), (topic: WorkspaceTopic) => {
          Row() {
            Text(topic.name)
              .layoutWeight(1)
              .fontSize(12)
              .fontColor(this.assocTopicId === topic.id ? '#FFFFFF' : C_AMBER)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
          .width('31.5%')
          .height(34)
          .padding({ left: 6, right: 6 })
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.assocTopicId === topic.id ? C_AMBER : C_AMBER_SOFT)
          .borderRadius(12)
          .margin({ right: 4, bottom: 8 })
          .onClick(() => {
            this.pickTopic(topic.id);
          })
        }, (topic: WorkspaceTopic) => `${topic.id}_${this.assocTopicId}`)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  ProjectTopicCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('项目与主题')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('+ 项目')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.showProjectForm = !this.showProjectForm;
          })
        Text('+ 主题')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_AMBER)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.showTopicForm = !this.showTopicForm;
          })
      }
      .width('100%')

      if (this.showProjectForm) {
        Column({ space: 8 }) {
          TextInput({ text: this.projectName, placeholder: '项目名称（如：官网改版 / 毕业设计）' })
            .height(40)
            .fontSize(13)
            .fontColor(C_INK)
            .placeholderColor(C_HINT)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
            .onChange((value: string) => {
              this.projectName = value;
            })
          TextInput({ text: this.projectDesc, placeholder: '项目说明（可选）' })
            .height(40)
            .fontSize(13)
            .fontColor(C_INK)
            .placeholderColor(C_HINT)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
            .onChange((value: string) => {
              this.projectDesc = value;
            })
          Row({ space: 8 }) {
            Button('取消')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .fontColor(C_SUB)
              .backgroundColor('#F1ECE1')
              .borderRadius(10)
              .onClick(() => {
                this.showProjectForm = false;
              })
            Button('保存项目')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .fontColor('#FFFFFF')
              .backgroundColor(C_PRIMARY)
              .borderRadius(10)
              .onClick(() => {
                this.createProject();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor('#FBF8F1')
        .borderRadius(12)
      }

      if (this.projects.length === 0) {
        Text('还没有项目。点击右上角「+ 项目」新建，用来归拢项目想法、事项和资料。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.projects, (project: WorkspaceProject) => {
            Column({ space: 4 }) {
              Row({ space: 5 }) {
                Circle({ width: 8, height: 8 })
                  .fill(project.color.length > 0 ? project.color : C_PRIMARY)
                Text(project.name)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C_INK)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')

              Text(project.description.length > 0 ? project.description : '暂无项目说明')
                .fontSize(10)
                .fontColor(C_SUB)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .lineHeight(15)
                .width('100%')
              Text(`${project.topicCount} 主题 · ${project.noteCount} 记录`)
                .fontSize(10)
                .fontColor(C_PRIMARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .width('31.5%')
            .alignItems(HorizontalAlign.Start)
            .padding(8)
            .backgroundColor(this.assocProjectId === project.id ? C_PRIMARY_SOFT : '#FBF8F1')
            .borderRadius(12)
            .border({
              width: this.assocProjectId === project.id ? 1.5 : 1,
              color: this.assocProjectId === project.id ? C_PRIMARY : C_LINE
            })
            .margin({ right: 4, bottom: 8 })
            .onClick(() => {
              this.pickProject(project.id);
            })
          }, (project: WorkspaceProject) => `${project.id}_${project.updatedAt}_${this.assocProjectId}`)
        }
        .width('100%')
      }

      if (this.showTopicForm) {
        Column({ space: 8 }) {
          Text(`归属项目：${this.currentProjectLabel()}`)
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
          TextInput({ text: this.topicName, placeholder: '主题名称（如：周报素材 / 旅行计划 / 发布准备）' })
            .height(40)
            .fontSize(13)
            .fontColor(C_INK)
            .placeholderColor(C_HINT)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
            .onChange((value: string) => {
              this.topicName = value;
            })
          TextInput({ text: this.topicDesc, placeholder: '主题说明 / 背景（可选）' })
            .height(40)
            .fontSize(13)
            .fontColor(C_INK)
            .placeholderColor(C_HINT)
            .backgroundColor(C_INPUT)
            .borderRadius(10)
            .onChange((value: string) => {
              this.topicDesc = value;
            })
          Row({ space: 8 }) {
            Button('取消')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .fontColor(C_SUB)
              .backgroundColor('#F1ECE1')
              .borderRadius(10)
              .onClick(() => {
                this.showTopicForm = false;
              })
            Button('保存主题')
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .fontColor('#FFFFFF')
              .backgroundColor(C_AMBER)
              .borderRadius(10)
              .onClick(() => {
                this.createTopic();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor('#FBF8F1')
        .borderRadius(12)
      }

      Divider().color(C_LINE)

      Row() {
        Text('主题（点开可持续追加与分析）')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        if (this.assocProjectId > 0) {
          Text(`当前项目：${this.currentProjectLabel()}`)
            .fontSize(10)
            .fontColor(C_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 130 })
        }
      }
      .width('100%')

      if (this.displayTopics().length === 0) {
        Text(this.topics.length === 0 ? '还没有主题。新建主题后，可围绕它持续追加语音 / 文字内容，AI 会关联上下文继续分析。'
          : '当前项目下暂无主题，可点击右上角「+ 主题」新建。')
          .fontSize(12)
          .fontColor(C_SUB)
          .lineHeight(18)
          .width('100%')
      } else {
        ForEach(this.displayTopics(), (topic: WorkspaceTopic) => {
          Column({ space: 5 }) {
            Row({ space: 8 }) {
              Text(topic.name)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(`${topic.noteCount} 条`)
                .fontSize(11)
                .fontColor(C_PRIMARY)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(8)
              Text('›')
                .fontSize(18)
                .fontColor(C_SUB)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (topic.description.length > 0) {
              Text(topic.description)
                .fontSize(12)
                .fontColor(C_SUB)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .lineHeight(17)
                .width('100%')
            }
            Row({ space: 8 }) {
              if (topic.projectName !== null && topic.projectName !== undefined && topic.projectName.length > 0) {
                Text(`项目：${topic.projectName}`)
                  .fontSize(10)
                  .fontColor(C_SUB)
              }
              if (topic.analysis !== null && topic.analysis !== undefined && topic.analysis.summary.length > 0) {
                Text('已分析')
                  .fontSize(10)
                  .fontColor(C_PRIMARY)
              } else {
                Text('待分析')
                  .fontSize(10)
                  .fontColor(C_AMBER)
              }
              Text(WorkspaceFiles.shortTime(topic.updatedAt))
                .fontSize(10)
                .fontColor(C_HINT)
            }
            .width('100%')
          }
          .width('100%')
          .padding(11)
          .backgroundColor('#FBF8F1')
          .borderRadius(12)
          .onClick(() => {
            this.openTopic(topic.id);
          })
        }, (topic: WorkspaceTopic) => `${topic.id}_${topic.updatedAt}_${topic.noteCount}_${topic.analyzedAt}`)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  TextFileCard() {
    Column({ space: 10 }) {
      Text('长文本 / 文件分析')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')

      TextArea({
        text: this.longText,
        placeholder: '粘贴会议纪要、需求文档、方案或任何长文本；AI 会关联当前项目/主题上下文，梳理重点、提炼关键点、补充增强并给出结论与可执行方案。'
      })
        .height(96)
        .width('100%')
        .maxLength(60000)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(12)
        .padding(10)
        .onChange((value: string) => {
          this.longText = value;
        })

      Row({ space: 8 }) {
        Button(this.analyzingText ? '整理分析中…' : '分析长文本')
          .layoutWeight(1)
          .height(40)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(this.analyzingText ? '#C9D3CF' : C_PRIMARY)
          .borderRadius(12)
          .enabled(!this.analyzingText)
          .onClick(() => {
            this.submitLongText();
          })
        Button(this.analyzingFile ? '解析中…' : '选择文件分析')
          .layoutWeight(1)
          .height(40)
          .fontSize(13)
          .fontColor(C_PRIMARY)
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .enabled(!this.analyzingFile)
          .onClick(() => {
            this.submitFile();
          })
      }
      .width('100%')

      if (this.fileHint.length > 0) {
        Text(this.fileHint)
          .fontSize(12)
          .fontColor(C_AMBER)
          .width('100%')
      }
      Text('支持 txt / md / csv / json / docx / xlsx / pptx / pdf，单文件 ≤ 5MB；分析结果可导出 Markdown、Word、Excel。')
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
        Text('还没有记录。点上方「开始语音拾取」说一句话，或粘贴一段长文本试试。')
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
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }
}
