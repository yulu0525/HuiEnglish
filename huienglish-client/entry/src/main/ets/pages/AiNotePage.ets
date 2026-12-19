import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ApiClient, WorkspaceAnalysis, WorkspaceAnalyzeResult, WorkspaceNote, WorkspaceExportFile } from '../core/http/ApiClient';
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
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

interface AiNoteParams {
  noteId?: number;
}

/**
 * AI 工作台记录详情：查看语音转写/长文本/文件提取内容，一键整理重点、摘要或深度分析，
 * 导出 Markdown / Word / Excel，或删除记录。
 */
@Entry
@Component
struct AiNotePage {
  @State noteId: number = 0;
  @State note: WorkspaceNote | null = null;
  @State loading: boolean = true;
  @State error: string = '';
  @State analyzing: boolean = false;
  @State analyzingMode: string = '';
  @State exporting: boolean = false;
  @State confirmDelete: boolean = false;
  private ctx: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    const params: AiNoteParams | undefined = router.getParams() as AiNoteParams | undefined;
    if (params !== undefined && params !== null && params.noteId !== undefined && params.noteId !== null) {
      this.noteId = params.noteId;
    }
    this.loadNote();
  }

  private async loadNote(): Promise<void> {
    if (this.noteId <= 0) {
      this.loading = false;
      this.error = '缺少记录编号';
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.loading = false;
      this.error = '请先登录后查看记录';
      return;
    }
    this.loading = true;
    this.error = '';
    try {
      this.note = await ApiClient.getWorkspaceNote(this.noteId);
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载记录失败';
    } finally {
      this.loading = false;
    }
  }

  private async analyze(mode: string): Promise<void> {
    if (this.analyzing || this.note === null) {
      return;
    }
    this.analyzing = true;
    this.analyzingMode = mode;
    try {
      const result: WorkspaceAnalyzeResult = await ApiClient.analyzeWorkspaceNote(this.noteId, mode);
      if (result.note !== undefined && result.note !== null) {
        this.note = result.note;
      } else {
        await this.loadNote();
      }
      promptAction.showToast({ message: `${WorkspaceFiles.modeLabel(mode)}完成` });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : 'AI 分析失败，请稍后重试' });
    } finally {
      this.analyzing = false;
      this.analyzingMode = '';
    }
  }

  private async exportFile(format: string): Promise<void> {
    if (this.exporting || this.note === null || this.ctx === null) {
      return;
    }
    this.exporting = true;
    try {
      const file: WorkspaceExportFile = await ApiClient.exportWorkspace('note', this.noteId, format);
      const fileName: string = WorkspaceFiles.safeFileName(this.note.title, format);
      await WorkspaceFiles.saveBinary(this.ctx, fileName, file.data);
      promptAction.showToast({ message: `已导出：${fileName}` });
    } catch (e) {
      const err: Error = e as Error;
      const msg: string = err.message.length > 0 ? err.message : '导出失败，请稍后重试';
      if (msg.toLowerCase().indexOf('cancel') < 0 && msg.indexOf('取消') < 0) {
        promptAction.showToast({ message: msg });
      }
    } finally {
      this.exporting = false;
    }
  }

  private async deleteNote(): Promise<void> {
    try {
      await ApiClient.deleteWorkspaceNote(this.noteId);
      promptAction.showToast({ message: '记录已删除' });
      router.back();
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '删除失败，请稍后重试' });
    }
  }

  private actionLabel(mode: string, label: string): string {
    if (this.analyzing && this.analyzingMode === mode) {
      return '处理中…';
    }
    return label;
  }

  private noteAnalysis(): WorkspaceAnalysis | null {
    if (this.note === null || this.note.analysis === undefined || this.note.analysis === null) {
      return null;
    }
    return this.note.analysis;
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
          Text('记录详情')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.note !== null) {
            Text('删除')
              .fontSize(13)
              .fontColor(C_DANGER)
              .padding({ left: 10, right: 6, top: 6, bottom: 6 })
              .onClick(() => {
                this.confirmDelete = true;
              })
          }
        }
        .width('100%')
        .padding({ top: 10 })

        if (this.loading) {
          Text('正在加载记录…')
            .fontSize(13)
            .fontColor(C_SUB)
            .width('100%')
            .padding(16)
        } else if (this.error.length > 0) {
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
                this.loadNote();
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        } else if (this.note !== null) {
          // 记录正文
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(WorkspaceFiles.noteTypeLabel(this.note!.noteType))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.note!.noteType === 'project_idea' ? C_AMBER : C_PRIMARY)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(this.note!.noteType === 'project_idea' ? C_AMBER_SOFT : C_PRIMARY_SOFT)
                .borderRadius(9)
              Text(WorkspaceFiles.sourceLabel(this.note!.source))
                .fontSize(11)
                .fontColor(C_SUB)
              Blank()
              Text(this.note!.analysis !== null && this.note!.analysis !== undefined ? '已分析' : '待分析')
                .fontSize(11)
                .fontColor(this.note!.analysis !== null && this.note!.analysis !== undefined ? C_PRIMARY : C_AMBER)
            }
            .width('100%')

            Text(this.note!.title)
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
              .lineHeight(27)
              .width('100%')

            Row({ space: 10 }) {
              Text(WorkspaceFiles.shortTime(this.note!.createdAt))
                .fontSize(11)
                .fontColor(C_HINT)
              if (this.note!.projectName !== null && this.note!.projectName !== undefined
                && this.note!.projectName.length > 0) {
                Text(`项目：${this.note!.projectName}`)
                  .fontSize(11)
                  .fontColor(C_SUB)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
              }
              if (this.note!.topicName !== null && this.note!.topicName !== undefined
                && this.note!.topicName.length > 0) {
                Text(`主题：${this.note!.topicName}`)
                  .fontSize(11)
                  .fontColor(C_AMBER)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
              }
            }
            .width('100%')

            if (this.note!.fileName !== undefined && this.note!.fileName !== null && this.note!.fileName.length > 0) {
              Text(`来源文件：${this.note!.fileName}`)
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
            }

            Divider().color(C_LINE)

            Text(this.note!.content)
              .fontSize(14)
              .fontColor(C_INK)
              .lineHeight(22)
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })

          // AI 分析操作
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text('AI 分析')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              Blank()
              Text('整理 / 摘要 / 深度分析')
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
                  this.analyze('organize');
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
                  this.analyze('summary');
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
                  this.analyze('deep');
                })
            }
            .width('100%')

            if (this.analyzing) {
              Text('AI 正在结合项目与主题上下文整理，请稍候…')
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })

          if (this.noteAnalysis() !== null) {
            AiAnalysisCard({ analysis: this.noteAnalysis(), showTitle: true })
          } else {
            Text('还没有分析结果。点击上方「整理重点」「重点摘要」或「深度分析」，AI 会提炼关键点、补充增强、推理并给出结论和可执行方案。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
              .width('100%')
              .padding(12)
              .backgroundColor('#FBF8F1')
              .borderRadius(12)
          }

          // 导出
          Column({ space: 10 }) {
            Row() {
              Text('导出')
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
                  this.exportFile('md');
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
                  this.exportFile('docx');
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
                  this.exportFile('xlsx');
                })
            }
            .width('100%')

            Text('导出内容包含记录正文、AI 分析与可执行方案；可保存到文件管理或分享给他人。')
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

          if (this.confirmDelete) {
            Row({ space: 8 }) {
              Text('确认删除这条记录？删除后不可恢复')
                .fontSize(12)
                .fontColor(C_DANGER)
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
                  this.deleteNote();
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
}
