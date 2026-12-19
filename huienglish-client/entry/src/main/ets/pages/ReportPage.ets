import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { VocabStore } from '../core/db/VocabStore';
import { ApiClient, ReportHighlight, ReportPayload, ReportSummary } from '../core/http/ApiClient';
import { SyncStore, SyncSummary } from '../core/sync/SyncStore';
import { DailyStatRow, VocabStats } from '../core/model/Types';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_TEAL: string = '#2F7D8C';

const RANGE_LABELS: string[] = ['今日', '本周', '本月', '全年'];
const RANGE_DAYS: number[] = [1, 7, 30, 365];
const RANGE_PERIODS: string[] = ['day', 'week', 'month', 'year'];
const TREND_LABELS: string[] = ['词汇', '查词', '时长', 'AI'];
const TREND_UNITS: string[] = ['词', '次', '分钟', '项'];

@Entry
@Component
struct ReportPage {
  @State rangeIndex: number = 1;
  @State rows: DailyStatRow[] = [];
  @State newTotal: number = 0;
  @State reviewTotal: number = 0;
  @State correctTotal: number = 0;
  @State durationSeconds: number = 0;
  @State activeDays: number = 0;
  @State wordClickTotal: number = 0;
  @State aiExampleTotal: number = 0;
  @State aiArticleTotal: number = 0;
  @State translateTotal: number = 0;
  @State totalWords: number = 0;
  @State masteredWords: number = 0;
  @State trendMode: number = 0;
  @State syncText: string = '';
  @State syncing: boolean = false;
  @State cloud: ReportPayload | null = null;
  @State cloudRange: string = '';
  private ctx: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.loadLocal();
  }

  onPageShow(): void {
    this.loadLocal();
    if (ApiClient.isLoggedIn() && !this.syncing && this.cloud === null) {
      this.syncThenLoad();
    }
  }

  private async loadLocal(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const rows: DailyStatRow[] = await VocabStore.dailyRows(this.ctx, RANGE_DAYS[this.rangeIndex]);
      this.rows = rows;
      let newCnt: number = 0;
      let reviewCnt: number = 0;
      let correctCnt: number = 0;
      let duration: number = 0;
      let active: number = 0;
      let clicks: number = 0;
      let examples: number = 0;
      let articles: number = 0;
      let translates: number = 0;
      for (const row of rows) {
        newCnt += row.newWordCount;
        reviewCnt += row.reviewWordCount;
        correctCnt += row.correctWordCount;
        duration += row.durationSeconds;
        clicks += row.wordClickCount;
        examples += row.aiExampleCount;
        articles += row.aiArticleCount;
        translates += row.translateCount;
        if (row.newWordCount > 0 || row.reviewWordCount > 0 || row.wordClickCount > 0
          || row.aiExampleCount > 0 || row.aiArticleCount > 0 || row.translateCount > 0
          || row.durationSeconds > 0) {
          active += 1;
        }
      }
      this.newTotal = newCnt;
      this.reviewTotal = reviewCnt;
      this.correctTotal = correctCnt;
      this.durationSeconds = duration;
      this.activeDays = active;
      this.wordClickTotal = clicks;
      this.aiExampleTotal = examples;
      this.aiArticleTotal = articles;
      this.translateTotal = translates;
      const stats: VocabStats = await VocabStore.stats(this.ctx);
      this.totalWords = stats.total;
      this.masteredWords = stats.mastered;
    } catch (e) {
      console.warn(`load report local failed: ${JSON.stringify(e)}`);
    }
  }

  /** 先同步本地生词 / 复习 / 学习时长到云端，再拉取云端同口径报表 */
  private async syncThenLoad(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      promptAction.showToast({ message: '请先在「我的」里登录' });
      return;
    }
    if (this.syncing) {
      return;
    }
    this.syncing = true;
    this.syncText = '正在同步学习数据到云端...';
    let syncError: string = '';
    try {
      const sync: SyncSummary = await SyncStore.syncNow(this.ctx);
      if (sync.error.length > 0) {
        syncError = sync.error;
        this.syncText = `同步失败：${sync.error}`;
      } else {
        this.syncText = `已同步：上传 ${sync.pushed} 条，拉回 ${sync.pulled} 条`;
      }
    } catch (e) {
      syncError = (e as Error).message;
      this.syncText = `同步失败：${syncError}`;
    }
    try {
      const summary: ReportSummary = await ApiClient.reportSummary(RANGE_PERIODS[this.rangeIndex],
        VocabStore.todayKey());
      this.cloud = summary.payload;
      this.cloudRange = `${summary.startDate} ~ ${summary.endDate}`;
      if (syncError.length === 0) {
        this.syncText = `${this.syncText} · 云端报表已更新`;
      }
    } catch (e) {
      this.cloud = null;
      this.syncText = `获取云端报表失败：${(e as Error).message}`;
    }
    this.syncing = false;
  }

  private durationText(seconds: number): string {
    if (seconds <= 0) {
      return '0 分';
    }
    if (seconds < 60) {
      return `${seconds} 秒`;
    }
    const mins: number = Math.floor(seconds / 60);
    if (mins < 60) {
      return `${mins} 分`;
    }
    return `${Math.floor(mins / 60)} 时 ${mins % 60} 分`;
  }

  private rateText(): string {
    if (this.reviewTotal <= 0) {
      return '--';
    }
    return `${Math.round(this.correctTotal * 100 / this.reviewTotal)}%`;
  }

  private cloudRateText(): string {
    if (this.cloud === null || this.cloud.reviewWordCount <= 0) {
      return '--';
    }
    const rate: number = this.cloud.correctRate;
    if (rate === undefined || rate === null || isNaN(rate)) {
      return '--';
    }
    // 服务端 correctRate 已是百分数（0-100），不能再乘 100
    const clamped: number = Math.max(0, Math.min(100, rate));
    return `${Math.round(clamped)}%`;
  }

  private pNum(v: number | undefined): number {
    return v === undefined || v === null ? 0 : v;
  }

  private cloudHighlights(): ReportHighlight[] {
    if (this.cloud === null || this.cloud.highlights === undefined || this.cloud.highlights === null) {
      return [];
    }
    return this.cloud.highlights;
  }

  private cloudSuggestions(): string[] {
    if (this.cloud === null || this.cloud.suggestions === undefined || this.cloud.suggestions === null) {
      return [];
    }
    return this.cloud.suggestions;
  }

  /** 当前趋势维度对应的每日数值 */
  private trendValue(row: DailyStatRow): number {
    if (this.trendMode === 1) {
      return row.wordClickCount;
    }
    if (this.trendMode === 2) {
      return Math.round(row.durationSeconds / 60);
    }
    if (this.trendMode === 3) {
      return row.aiExampleCount + row.aiArticleCount + row.translateCount;
    }
    return row.newWordCount + row.reviewWordCount;
  }

  private trendMax(): number {
    let max: number = 0;
    for (const row of this.rows) {
      const v: number = this.trendValue(row);
      if (v > max) {
        max = v;
      }
    }
    return max;
  }

  private barHeight(row: DailyStatRow): number {
    const v: number = this.trendValue(row);
    if (v <= 0) {
      return 4;
    }
    const max: number = this.trendMax();
    if (max <= 0) {
      return 4;
    }
    return 6 + Math.round((v * 80) / max);
  }

  private barColor(row: DailyStatRow): string {
    if (this.trendValue(row) <= 0) {
      return '#DCD3C4';
    }
    if (this.trendMode === 0) {
      return row.newWordCount > 0 ? C_AMBER : C_PRIMARY;
    }
    if (this.trendMode === 1) {
      return C_PRIMARY;
    }
    if (this.trendMode === 2) {
      return C_TEAL;
    }
    return C_AMBER;
  }

  /** 最近 7 天明细 */
  private recentRows(): DailyStatRow[] {
    if (this.rows.length <= 7) {
      return this.rows;
    }
    return this.rows.slice(this.rows.length - 7);
  }

  private rowSummary(row: DailyStatRow): string {
    return `新学 ${row.newWordCount} · 复习 ${row.reviewWordCount} · 查词 ${row.wordClickCount}`
      + ` · AI ${row.aiExampleCount + row.aiArticleCount + row.translateCount} · 时长 ${this.durationText(row.durationSeconds)}`;
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('学习报表')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('本地实时聚合')
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 8 })

      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            ForEach(RANGE_LABELS, (label: string, index: number) => {
              Text(label)
                .fontSize(14)
                .layoutWeight(1)
                .textAlign(TextAlign.Center)
                .height(36)
                .fontColor(this.rangeIndex === index ? Color.White : C_INK)
                .backgroundColor(this.rangeIndex === index ? C_PRIMARY : C_CARD)
                .borderRadius(10)
                .border({ width: 1, color: C_LINE })
                .onClick(() => {
                  if (this.rangeIndex !== index) {
                    this.rangeIndex = index;
                    this.cloud = null;
                    this.syncText = '';
                    this.loadLocal();
                  }
                })
            }, (label: string) => label)
          }
          .width('100%')

          // 学习时长总览
          Row() {
            Column({ space: 4 }) {
              Text('学习时长')
                .fontSize(12)
                .fontColor(C_SUB)
              Text(this.durationText(this.durationSeconds))
                .fontSize(26)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
            }
            .alignItems(HorizontalAlign.Start)

            Blank()

            Column({ space: 4 }) {
              Text(`活跃 ${this.activeDays} 天`)
                .fontSize(13)
                .fontColor(C_INK)
              Text(`记录 ${this.rows.length} 天`)
                .fontSize(11)
                .fontColor(C_SUB)
            }
            .alignItems(HorizontalAlign.End)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 14 })
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          // 核心学习指标
          Row({ space: 10 }) {
            this.Metric('新学词汇', `${this.newTotal}`, C_PRIMARY)
            this.Metric('复习次数', `${this.reviewTotal}`, C_PRIMARY)
            this.Metric('正确率', this.rateText(), C_AMBER)
          }
          .width('100%')

          Row({ space: 10 }) {
            this.Metric('点击查词', `${this.wordClickTotal}`, C_TEAL)
            this.Metric('生词本', `${this.totalWords}`, C_INK)
            this.Metric('已掌握', `${this.masteredWords}`, C_PRIMARY)
          }
          .width('100%')

          // AI 学习统计
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              this.SectionTag('AI 辅助学习')
              Text('本机统计 · 新生成计入')
                .fontSize(11)
                .fontColor(C_SUB)
              Blank()
            }
            .width('100%')

            Row({ space: 10 }) {
              this.Metric('AI 例句(条)', `${this.aiExampleTotal}`, C_AMBER)
              this.Metric('AI 文章(篇)', `${this.aiArticleTotal}`, C_PRIMARY)
              this.Metric('全文翻译(次)', `${this.translateTotal}`, C_TEAL)
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          // 学习趋势
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text('学习趋势')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
              Text(`单位：${TREND_UNITS[this.trendMode]}`)
                .fontSize(10)
                .fontColor(C_SUB)
              Blank()
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach(TREND_LABELS, (label: string, index: number) => {
                Text(label)
                  .fontSize(11)
                  .fontColor(this.trendMode === index ? Color.White : C_SUB)
                  .backgroundColor(this.trendMode === index ? C_PRIMARY : '#F1EADF')
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .onClick(() => {
                    this.trendMode = index;
                  })
              }, (label: string) => label)
            }
            .width('100%')

            if (this.rows.length === 0) {
              Text('本周期还没有学习记录，去复习或读一篇文章吧')
                .fontSize(13)
                .fontColor(C_SUB)
                .width('100%')
            } else {
              Row() {
                ForEach(this.rows, (row: DailyStatRow) => {
                  Column({ space: 3 }) {
                    if (this.rows.length <= 8) {
                      Text(`${this.trendValue(row)}`)
                        .fontSize(9)
                        .fontColor(C_SUB)
                    }
                    Column()
                      .width(10)
                      .height(this.barHeight(row))
                      .backgroundColor(this.barColor(row))
                      .borderRadius(3)
                    if (this.rows.length <= 8) {
                      Text(row.statDate.substring(5))
                        .fontSize(9)
                        .fontColor(C_SUB)
                    }
                  }
                  .layoutWeight(1)
                  .constraintSize({ minHeight: 110 })
                  .justifyContent(FlexAlign.End)
                  .alignItems(HorizontalAlign.Center)
                }, (row: DailyStatRow) => row.statDate)
              }
              .width('100%')
              .height(120)
              .alignItems(VerticalAlign.Bottom)
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          // 最近 7 天明细
          if (this.recentRows().length > 0) {
            Column({ space: 8 }) {
              Row() {
                Text(`最近 ${this.recentRows().length} 天明细`)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_INK)
                Blank()
              }
              .width('100%')
              ForEach(this.recentRows(), (row: DailyStatRow) => {
                Column({ space: 3 }) {
                  Text(row.statDate)
                    .fontSize(12)
                    .fontColor(C_INK)
                  Text(this.rowSummary(row))
                    .fontSize(11)
                    .fontColor(C_SUB)
                    .width('100%')
                }
                .width('100%')
                .padding({ top: 6, bottom: 6 })
                .alignItems(HorizontalAlign.Start)
              }, (row: DailyStatRow) => row.statDate)
            }
            .width('100%')
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
          }

          // 云端报表
          Column({ space: 10 }) {
            Row() {
              Text('云端报表')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
              Blank()
              if (this.cloud !== null) {
                Text(this.cloudRange)
                  .fontSize(10)
                  .fontColor(C_SUB)
              }
            }
            .width('100%')

            Text('登录后先把本地生词本 / 复习记录 / 学习时长 / 点词计数同步到云端，再拉取同口径的日 / 周 / 月 / 年报表（含 AI 用量、亮点与建议）')
              .fontSize(12)
              .fontColor(C_SUB)
              .width('100%')

            Button(this.syncing ? '同步中...' : (this.cloud !== null ? '同步并刷新云端报表' : '同步到云端并拉取报表'))
              .width('100%')
              .height(42)
              .fontSize(14)
              .backgroundColor('#E7F1ED')
              .fontColor(C_PRIMARY)
              .enabled(!this.syncing)
              .onClick(() => {
                this.syncThenLoad();
              })

            if (this.syncText.length > 0) {
              Text(this.syncText)
                .fontSize(13)
                .fontColor(C_AMBER)
                .width('100%')
            }

            if (this.cloud !== null) {
              Row({ space: 10 }) {
                this.Metric('新学', `${this.cloud!.newWordCount}`, C_PRIMARY)
                this.Metric('复习', `${this.cloud!.reviewWordCount}`, C_PRIMARY)
                this.Metric('正确率', this.cloudRateText(), C_AMBER)
              }
              .width('100%')

              Row({ space: 10 }) {
                this.Metric('学习时长', this.durationText(this.cloud!.durationSeconds), C_PRIMARY)
                this.Metric('活跃天数', `${this.cloud!.activeDayCount}`, C_AMBER)
                this.Metric('连续打卡', `${this.cloud!.streakDays} 天`, C_PRIMARY)
              }
              .width('100%')

              Row({ space: 10 }) {
                this.Metric('AI 文章(篇)', `${this.pNum(this.cloud!.aiArticleCount)}`, C_PRIMARY)
                this.Metric('AI 例句(条)', `${this.pNum(this.cloud!.aiExampleCount)}`, C_AMBER)
                this.Metric('AI 翻译(次)', `${this.pNum(this.cloud!.aiTranslateCount)}`, C_TEAL)
              }
              .width('100%')

              Row({ space: 10 }) {
                this.Metric('技巧阅读(条)', `${this.pNum(this.cloud!.tipReadCount)}`, C_TEAL)
                this.Metric('造句批改(次)', `${this.pNum(this.cloud!.practiceCount)}`, C_AMBER)
                this.Metric('造句达标(次)', `${this.pNum(this.cloud!.practiceCorrectCount)}`, C_PRIMARY)
              }
              .width('100%')

              Text(`AI 联想 ${this.pNum(this.cloud!.aiAssocCount)} 次 · AI 场景词 ${this.pNum(this.cloud!.aiSceneCount)} 个`
                + ` · AI 调用 ${this.pNum(this.cloud!.aiCallCount)} 次`
                + ` · 消耗 ${this.pNum(this.cloud!.aiTokenCount)} tokens`)
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')

              Text(`累计 ${this.cloud!.totalWordCount} 词 · 已掌握 ${this.cloud!.masteredWordCount} 词`
                + ` · 点词查词 ${this.pNum(this.cloud!.wordClickCount)} 次`
                + ` · 本周期打卡 ${this.cloud!.checkInDayCount} 天`)
                .fontSize(12)
                .fontColor(C_INK)
                .width('100%')

              if (this.cloudHighlights().length > 0) {
                Column({ space: 4 }) {
                  Text('学习亮点')
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .width('100%')
                  ForEach(this.cloudHighlights(), (item: ReportHighlight) => {
                    Text(`• ${item.title}：${item.detail}`)
                      .fontSize(12)
                      .fontColor(C_INK)
                      .width('100%')
                  }, (item: ReportHighlight) => `${item.type}-${item.title}`)
                }
                .width('100%')
              }

              if (this.cloudSuggestions().length > 0) {
                Column({ space: 4 }) {
                  Text('学习建议')
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .width('100%')
                  ForEach(this.cloudSuggestions(), (item: string, idx: number) => {
                    Text(`• ${item}`)
                      .fontSize(12)
                      .fontColor(C_SUB)
                      .width('100%')
                  }, (item: string, idx: number) => `${idx}-${item}`)
                }
                .width('100%')
              }
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          Text('')
            .height(12)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }

  @Builder
  SectionTag(label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(C_PRIMARY)
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .backgroundColor('#E7F1ED')
      .borderRadius(8)
  }

  @Builder
  Metric(label: string, value: string, color: string) {
    Column({ space: 4 }) {
      Text(value)
        .fontSize(value.length > 5 ? 18 : 22)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
        .maxLines(1)
      Text(label)
        .fontSize(12)
        .fontColor(C_SUB)
    }
    .layoutWeight(1)
    .padding({ top: 12, bottom: 12 })
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_LINE })
  }
}
