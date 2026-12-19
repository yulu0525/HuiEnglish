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
import { WorkspaceAssociationPicker } from '../components/WorkspaceAssociationPicker';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_INPUT: string = '#F7F4EC';
const C_HINT: string = '#9AA7A2';

/**
 * 长文本 / 文件分析：粘贴长文或选择文档（txt/md/csv/json/docx/xlsx/pptx/pdf，≤5MB），
 * 关联项目与主题后由 AI 整理分析，完成后进入记录详情。
 */
@Entry
@Component
struct AiTextFilePage {
  @State loggedIn: boolean = false;
  @State longText: string = '';
  @State analyzingText: boolean = false;
  @State analyzingFile: boolean = false;
  @State fileHint: string = '';
  @State projects: WorkspaceProject[] = [];
  @State topics: WorkspaceTopic[] = [];
  @State assocProjectId: number = 0;
  @State assocTopicId: number = 0;

  private ctx: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.reload();
  }

  onPageShow(): void {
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
      console.warn(`[AiTextFilePage] reload failed: ${err.message}`);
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
    promptAction.showToast({ message: '请先登录后再使用 AI 分析' });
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
          Text('长文本 / 文件分析')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
        }
        .width('100%')

        if (!this.loggedIn) {
          Row({ space: 8 }) {
            Text('未登录：登录后可保存分析记录并使用 AI 整理')
              .fontSize(12)
              .fontColor('#8A4B3E')
              .layoutWeight(1)
            Text('去登录')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor('#B9722A')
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
            text: this.longText,
            placeholder: '粘贴会议纪要、需求文档、方案或任何长文本；AI 会关联当前项目/主题上下文，梳理重点、提炼关键点、补充增强并给出结论与可执行方案。'
          })
            .height(140)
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

          Text('关联项目 / 主题（可选）')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_SUB)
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
            Button(this.analyzingText ? '整理分析中…' : '分析长文本')
              .layoutWeight(1)
              .height(42)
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
              .height(42)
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
              .fontColor('#B9722A')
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
