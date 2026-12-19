import { WorkspaceAnalysis, WorkspaceActionItem } from '../core/http/ApiClient';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';

const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

/**
 * AI 分析结果卡片：摘要 / 关键点 / 重点关注 / 补充增强 / 推理判断 / 结论 / 可执行方案。
 * 记录详情页、主题页共用；analysis 为空时不渲染。
 */
@Component
export struct AiAnalysisCard {
  @Prop analysis: WorkspaceAnalysis | null = null;
  @Prop showTitle: boolean = true;

  private priorityColor(priority: string): string {
    if (priority === '高') {
      return C_DANGER;
    }
    if (priority === '低') {
      return C_PRIMARY;
    }
    return C_AMBER;
  }

  private priorityBg(priority: string): string {
    if (priority === '高') {
      return C_DANGER_SOFT;
    }
    if (priority === '低') {
      return C_PRIMARY_SOFT;
    }
    return C_AMBER_SOFT;
  }

  @Builder
  SectionTitle(title: string) {
    Row({ space: 6 }) {
      Row() {
      }
      .width(3)
      .height(13)
      .borderRadius(2)
      .backgroundColor(C_PRIMARY)
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
    }
    .width('100%')
  }

  @Builder
  BulletList(items: string[]) {
    Column({ space: 6 }) {
      ForEach(items, (item: string, index: number) => {
        Row({ space: 7 }) {
          Text('•')
            .fontSize(13)
            .fontColor(C_PRIMARY)
          Text(item)
            .fontSize(13)
            .fontColor(C_INK)
            .lineHeight(20)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (item: string, index: number) => `${index}_${item.substring(0, Math.min(12, item.length))}`)
    }
    .width('100%')
  }

  build() {
    if (this.analysis !== null) {
      Column({ space: 12 }) {
        if (this.showTitle) {
          Row() {
            Text('AI 分析')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Blank()
            Text(this.analysis!.aiGenerated ? 'AI 生成 · 仅供参考' : '本地规则整理')
              .fontSize(11)
              .fontColor(C_SUB)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.analysis!.aiGenerated ? C_PRIMARY_SOFT : C_AMBER_SOFT)
              .borderRadius(10)
          }
          .width('100%')
          Text(`模式：${WorkspaceFiles.modeLabel(this.analysis!.mode)}`)
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
        }

        if (this.analysis!.summary.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle('摘要')
            Text(this.analysis!.summary)
              .fontSize(14)
              .fontColor(C_INK)
              .lineHeight(21)
              .width('100%')
          }
          .width('100%')
        }

        if (this.analysis!.keyPoints.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle(`关键点（${this.analysis!.keyPoints.length}）`)
            this.BulletList(this.analysis!.keyPoints)
          }
          .width('100%')
        }

        if (this.analysis!.highlights.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle('重点关注')
            this.BulletList(this.analysis!.highlights)
          }
          .width('100%')
        }

        if (this.analysis!.enhancement.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle('补充增强')
            Text(this.analysis!.enhancement)
              .fontSize(13)
              .fontColor(C_INK)
              .lineHeight(20)
              .width('100%')
              .padding(10)
              .backgroundColor('#F7F4EC')
              .borderRadius(10)
          }
          .width('100%')
        }

        if (this.analysis!.inferences.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle('推理判断')
            this.BulletList(this.analysis!.inferences)
          }
          .width('100%')
        }

        if (this.analysis!.conclusion.length > 0) {
          Column({ space: 6 }) {
            this.SectionTitle('结论')
            Text(this.analysis!.conclusion)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .lineHeight(21)
              .width('100%')
              .padding(10)
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
          }
          .width('100%')
        }

        if (this.analysis!.actionPlan.length > 0) {
          Column({ space: 8 }) {
            this.SectionTitle(`可执行方案（${this.analysis!.actionPlan.length}）`)
            ForEach(this.analysis!.actionPlan, (action: WorkspaceActionItem, index: number) => {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Text(`${index + 1}`)
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(C_PRIMARY)
                    .width(22)
                    .height(22)
                    .textAlign(TextAlign.Center)
                    .backgroundColor(C_PRIMARY_SOFT)
                    .borderRadius(11)
                  Text(action.action)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(C_INK)
                    .lineHeight(20)
                    .layoutWeight(1)
                  Text(action.priority)
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.priorityColor(action.priority))
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .backgroundColor(this.priorityBg(action.priority))
                    .borderRadius(8)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                if (action.dueHint.length > 0 || action.rationale.length > 0) {
                  Text(WorkspaceFiles.joinMeta(action.dueHint, action.rationale))
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .lineHeight(18)
                    .width('100%')
                    .padding({ left: 30 })
                }
              }
              .width('100%')
              .padding(10)
              .backgroundColor('#FBF8F1')
              .borderRadius(10)
              .border({ width: 1, color: C_LINE })
            }, (action: WorkspaceActionItem, index: number) => `${index}_${action.action.substring(0, Math.min(12, action.action.length))}`)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(C_CARD)
      .borderRadius(16)
      .border({ width: 1, color: C_LINE })
    }
  }
}
