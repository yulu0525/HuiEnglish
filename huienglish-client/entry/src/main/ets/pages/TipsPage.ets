import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  TipDrillResult,
  TipExample,
  TipItem,
  TipListResult
} from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';
import { Pronouncer } from '../core/speech/Pronouncer';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_DANGER: string = '#9B3B2E';

interface DomainOption {
  key: string;
  label: string;
}

const DOMAIN_OPTIONS: DomainOption[] = [
  { key: '', label: '全部' },
  { key: 'collocation', label: '词汇搭配' },
  { key: 'grammar', label: '语法避坑' },
  { key: 'writing', label: '写作表达' },
  { key: 'speaking', label: '口语交际' },
  { key: 'reading', label: '阅读技巧' },
  { key: 'exam', label: '应试策略' },
  { key: 'culture', label: '跨文化' }
];

const LEVEL_OPTIONS: string[] = ['', 'A2', 'B1', 'B2', 'CET4', 'CET6'];
/** 每批展示的技巧数量 */
const BATCH_SIZE: number = 12;
/** 一次拉取分页大小（服务端上限 30） */
const FETCH_PAGE_SIZE: number = 30;

/**
 * 英语使用技巧中心：
 * 分类 / 水平筛选 + 每日技巧 + 技巧卡（正误对比、原因、例句、30 秒微练习）。
 * 内容来自服务端人工审校的种子技巧，不消耗 AI 额度；阅读与微练习结果写入用户掌握度与日报计数。
 */
@Entry
@Component
struct TipsPage {
  @State loggedIn: boolean = false;
  @State domain: string = '';
  @State level: string = '';
  @State daily: TipItem | null = null;
  @State items: TipItem[] = [];
  @State totalCount: number = 0;
  @State loading: boolean = false;
  @State error: string = '';
  @State expandedId: number = 0;
  @State readIds: number[] = [];
  @State masteredIds: number[] = [];
  @State drillChoice: number = -1;
  @State drillResult: TipDrillResult | null = null;
  @State drillLoading: boolean = false;

  private ctx: common.UIAbilityContext | null = null;
  private listSeq: number = 0;
  private loadedOnce: boolean = false;
  private studyStart: number = 0;
  /** 当前筛选条件下的全部技巧（排除每日技巧后作为换批池） */
  private allItems: TipItem[] = [];
  /** 本轮尚未展示的技巧，按随机顺序排列 */
  private remaining: TipItem[] = [];

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
  }

  onPageShow(): void {
    this.studyStart = Date.now();
    const logged: boolean = ApiClient.isLoggedIn();
    const changed: boolean = logged !== this.loggedIn;
    this.loggedIn = logged;
    if (logged && (!this.loadedOnce || changed)) {
      this.loadedOnce = true;
      this.reloadAll();
    } else if (!logged) {
      this.loadedOnce = false;
    }
  }

  onPageHide(): void {
    this.flushStudy();
  }

  aboutToDisappear(): void {
    this.flushStudy();
  }

  private async flushStudy(): Promise<void> {
    if (this.ctx === null || this.studyStart <= 0) {
      return;
    }
    const seconds: number = Math.round((Date.now() - this.studyStart) / 1000);
    this.studyStart = 0;
    await VocabStore.addStudySeconds(this.ctx, seconds);
  }

  // ------------------------------------------------------------------ 数据加载

  private async loadDaily(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      return;
    }
    try {
      const res = await ApiClient.getDailyTip();
      if (res.item !== undefined && res.item !== null) {
        this.daily = res.item;
      }
    } catch (e) {
      console.warn(`loadDailyTip failed: ${JSON.stringify(e)}`);
    }
  }

  private async reloadAll(): Promise<void> {
    await this.loadDaily();
    await this.loadList();
  }

  /** 拉取当前筛选条件下的全部技巧（服务端按 id 游标分页，60 条最多 2 页），供本地「换一批」随机分批 */
  private async fetchAllTips(seq: number): Promise<TipItem[]> {
    const all: TipItem[] = [];
    const seen: Set<number> = new Set<number>();
    let cursor: number = 0;
    for (let page = 0; page < 10; page++) {
      const res: TipListResult = await ApiClient.getTips(this.domain, this.level, cursor, FETCH_PAGE_SIZE);
      if (seq !== this.listSeq) {
        return [];
      }
      const rows: TipItem[] = res.items === undefined || res.items === null ? [] : res.items;
      for (const row of rows) {
        if (!seen.has(row.id)) {
          seen.add(row.id);
          all.push(row);
        }
      }
      const next: number = res.nextCursor === undefined || res.nextCursor === null ? 0 : res.nextCursor;
      if (res.hasMore !== true || next <= cursor || rows.length === 0) {
        break;
      }
      cursor = next;
    }
    return all;
  }

  private async loadList(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      return;
    }
    this.loading = true;
    this.error = '';
    this.expandedId = 0;
    this.resetDrill();
    this.items = [];
    this.allItems = [];
    this.remaining = [];
    this.totalCount = 0;
    this.listSeq += 1;
    const seq: number = this.listSeq;
    try {
      const all: TipItem[] = await this.fetchAllTips(seq);
      if (seq !== this.listSeq) {
        return;
      }
      this.allItems = all;
      this.remaining = this.shuffleTips(this.candidates());
      this.totalCount = this.remaining.length;
      this.takeBatch();
    } catch (e) {
      if (seq === this.listSeq) {
        const err: Error = e as Error;
        this.error = err.message !== undefined && err.message.length > 0
          ? err.message : '技巧加载失败，请检查网络后重试';
      }
    } finally {
      if (seq === this.listSeq) {
        this.loading = false;
      }
    }
  }

  /** 可抽入批次的技巧：排除顶部已单独展示的每日技巧 */
  private candidates(): TipItem[] {
    const out: TipItem[] = [];
    const dailyId: number = this.daily === null ? -1 : this.daily.id;
    for (const item of this.allItems) {
      if (item.id !== dailyId) {
        out.push(item);
      }
    }
    return out;
  }

  private shuffleTips(list: TipItem[]): TipItem[] {
    const arr: TipItem[] = list.slice();
    for (let i = arr.length - 1; i > 0; i--) {
      const j: number = Math.floor(Math.random() * (i + 1));
      const tmp: TipItem = arr[i];
      arr[i] = arr[j];
      arr[j] = tmp;
    }
    return arr;
  }

  /** 从剩余池中取出下一批；池子轮完后重新洗牌，尽量保证首批首条与上一批不同 */
  private takeBatch(): void {
    const pool: TipItem[] = this.candidates();
    if (pool.length === 0) {
      this.items = [];
      this.remaining = [];
      this.expandedId = 0;
      this.resetDrill();
      return;
    }
    const prevFirstId: number = this.items.length > 0 ? this.items[0].id : 0;
    if (this.remaining.length === 0) {
      this.remaining = this.shuffleTips(pool);
    }
    if (this.remaining.length > 1 && this.remaining[0].id === prevFirstId) {
      const tmp: TipItem = this.remaining[0];
      this.remaining[0] = this.remaining[1];
      this.remaining[1] = tmp;
    }
    const picked: TipItem[] = [];
    const need: number = Math.min(BATCH_SIZE, pool.length);
    while (picked.length < need) {
      if (this.remaining.length === 0) {
        const pickedIds: Set<number> = new Set<number>();
        for (const p of picked) {
          pickedIds.add(p.id);
        }
        const rest: TipItem[] = [];
        for (const c of pool) {
          if (!pickedIds.has(c.id)) {
            rest.push(c);
          }
        }
        if (rest.length === 0) {
          break;
        }
        this.remaining = this.shuffleTips(rest);
        if (this.remaining.length > 1 && this.remaining[0].id === prevFirstId) {
          const tmp: TipItem = this.remaining[0];
          this.remaining[0] = this.remaining[1];
          this.remaining[1] = tmp;
        }
      }
      const next: TipItem = this.remaining[0];
      this.remaining = this.remaining.slice(1);
      picked.push(next);
    }
    this.items = picked;
    this.expandedId = 0;
    this.resetDrill();
  }

  private selectDomain(key: string): void {
    if (this.domain === key) {
      return;
    }
    this.domain = key;
    this.loadList();
  }

  private selectLevel(level: string): void {
    if (this.level === level) {
      return;
    }
    this.level = level;
    this.loadList();
  }

  private retry(): void {
    this.reloadAll();
  }

  // ------------------------------------------------------------------ 交互

  private resetDrill(): void {
    this.drillChoice = -1;
    this.drillResult = null;
    this.drillLoading = false;
  }

  private toggleItem(item: TipItem): void {
    if (this.expandedId === item.id) {
      this.expandedId = 0;
      this.resetDrill();
      return;
    }
    this.expandedId = item.id;
    this.resetDrill();
    this.markRead(item);
  }

  private isRead(item: TipItem): boolean {
    return item.read || this.readIds.indexOf(item.id) >= 0;
  }

  private isMastered(item: TipItem): boolean {
    return item.mastered || this.masteredIds.indexOf(item.id) >= 0;
  }

  private async markRead(item: TipItem): Promise<void> {
    if (!ApiClient.isLoggedIn() || this.isRead(item)) {
      return;
    }
    try {
      const res = await ApiClient.markTipRead(item.id);
      if (this.readIds.indexOf(item.id) < 0) {
        this.readIds = this.readIds.concat([item.id]);
      }
      if (res.mastered && this.masteredIds.indexOf(item.id) < 0) {
        this.masteredIds = this.masteredIds.concat([item.id]);
      }
      if (res.firstRead && this.ctx !== null) {
        await VocabStore.bumpDailyCounter(this.ctx, 'tip_read_count', 1);
      }
    } catch (e) {
      console.warn(`markTipRead failed id=${item.id}: ${JSON.stringify(e)}`);
    }
  }

  private chooseDrill(optionIndex: number): void {
    if (this.drillLoading || this.drillResult !== null) {
      return;
    }
    this.drillChoice = optionIndex;
  }

  private async submitDrill(item: TipItem): Promise<void> {
    if (this.drillChoice < 0) {
      promptAction.showToast({ message: '请先选择一个答案' });
      return;
    }
    if (this.drillLoading) {
      return;
    }
    this.drillLoading = true;
    try {
      const res: TipDrillResult = await ApiClient.submitTipDrill(item.id, this.drillChoice);
      this.drillResult = res;
      if (res.mastered && this.masteredIds.indexOf(item.id) < 0) {
        this.masteredIds = this.masteredIds.concat([item.id]);
      }
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: `提交失败：${err.message}` });
    } finally {
      this.drillLoading = false;
    }
  }

  private optionMark(item: TipItem, oi: number): string {
    const drill = item.drill;
    if (drill === null || drill === undefined) {
      return '○';
    }
    if (this.drillResult !== null) {
      if (oi === this.drillResult.answerIndex) {
        return '✓';
      }
      if (oi === this.drillChoice && !this.drillResult.correct) {
        return '✗';
      }
      return '○';
    }
    return this.drillChoice === oi ? '●' : '○';
  }

  private optionColor(item: TipItem, oi: number): string {
    if (this.drillResult !== null) {
      if (oi === this.drillResult.answerIndex) {
        return C_PRIMARY;
      }
      if (oi === this.drillChoice && !this.drillResult.correct) {
        return C_DANGER;
      }
      return C_SUB;
    }
    return this.drillChoice === oi ? C_PRIMARY : C_SUB;
  }

  private optionBg(item: TipItem, oi: number): string {
    if (this.drillResult !== null) {
      if (oi === this.drillResult.answerIndex) {
        return C_PRIMARY_SOFT;
      }
      if (oi === this.drillChoice && !this.drillResult.correct) {
        return '#F6DEDB';
      }
      return '#F7F4EC';
    }
    return this.drillChoice === oi ? C_PRIMARY_SOFT : '#F7F4EC';
  }

  private optionBorder(item: TipItem, oi: number): string {
    if (this.drillResult !== null) {
      if (oi === this.drillResult.answerIndex) {
        return C_PRIMARY;
      }
      if (oi === this.drillChoice && !this.drillResult.correct) {
        return C_DANGER;
      }
      return C_LINE;
    }
    return this.drillChoice === oi ? C_PRIMARY : C_LINE;
  }

  // ------------------------------------------------------------------ 视图

  @Builder
  DomainChip(opt: DomainOption) {
    Text(opt.label)
      .fontSize(12)
      .fontColor(this.domain === opt.key ? Color.White : C_SUB)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(this.domain === opt.key ? C_PRIMARY : C_CARD)
      .borderRadius(14)
      .border({ width: 1, color: this.domain === opt.key ? C_PRIMARY : C_LINE })
      .onClick(() => {
        this.selectDomain(opt.key);
      })
  }

  @Builder
  LevelChip(levelKey: string) {
    Text(levelKey.length === 0 ? '全部水平' : levelKey)
      .fontSize(12)
      .fontColor(this.level === levelKey ? C_PRIMARY : C_SUB)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor(this.level === levelKey ? C_PRIMARY_SOFT : C_CARD)
      .borderRadius(12)
      .border({ width: 1, color: this.level === levelKey ? C_PRIMARY : C_LINE })
      .onClick(() => {
        this.selectLevel(levelKey);
      })
  }

  @Builder
  TipDetail(item: TipItem) {
    Column({ space: 10 }) {
      Divider()
        .color(C_LINE)

      Text('为什么')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_PRIMARY)
        .width('100%')
      Text(item.explanation)
        .fontSize(13)
        .lineHeight(20)
        .fontColor(C_INK)
        .width('100%')

      if (item.examples !== undefined && item.examples !== null && item.examples.length > 0) {
        Text('例句')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .width('100%')
        ForEach(item.examples, (ex: TipExample, idx: number) => {
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text(ex.en)
                .fontSize(14)
                .lineHeight(20)
                .fontColor(C_INK)
                .width('100%')
              Text(ex.zh)
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('🔊')
              .fontSize(18)
              .padding(4)
              .onClick(() => {
                Pronouncer.speak(ex.en, 'en-US');
              })
          }
          .width('100%')
          .padding(10)
          .backgroundColor('#F7F4EC')
          .borderRadius(10)
        }, (ex: TipExample, idx: number) => `${item.id}-ex-${idx}`)
      }

      if (item.drill !== null && item.drill !== undefined) {
        Column({ space: 8 }) {
          Text('30 秒微练习')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_AMBER)
            .width('100%')
          Text(item.drill!.question)
            .fontSize(14)
            .lineHeight(20)
            .fontColor(C_INK)
            .width('100%')

          ForEach(item.drill!.options, (opt: string, oi: number) => {
            Row({ space: 8 }) {
              Text(this.optionMark(item, oi))
                .fontSize(12)
                .fontColor(this.optionColor(item, oi))
                .width(18)
              Text(opt)
                .fontSize(13)
                .lineHeight(19)
                .fontColor(C_INK)
                .layoutWeight(1)
            }
            .width('100%')
            .padding(10)
            .backgroundColor(this.optionBg(item, oi))
            .borderRadius(10)
            .border({ width: 1, color: this.optionBorder(item, oi) })
            .onClick(() => {
              this.chooseDrill(oi);
            })
          }, (opt: string, oi: number) => `${item.id}-opt-${oi}`)

          if (this.drillResult === null) {
            Button(this.drillLoading ? '提交中…' : '提交答案')
              .width('100%')
              .height(38)
              .fontSize(13)
              .backgroundColor(this.drillChoice >= 0 ? C_PRIMARY : '#C9D3CF')
              .fontColor(Color.White)
              .enabled(!this.drillLoading && this.drillChoice >= 0)
              .onClick(() => {
                this.submitDrill(item);
              })
          } else {
            Column({ space: 4 }) {
              Text(this.drillResult.correct
                ? '答对了！这条技巧已记为掌握。'
                : `答错了，正确答案是：${item.drill!.options[this.drillResult.answerIndex]}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.drillResult.correct ? C_PRIMARY : C_DANGER)
                .width('100%')
              Text(this.drillResult.explain)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(C_SUB)
                .width('100%')
            }
            .width('100%')

            Text('再做一次')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ top: 4, bottom: 4 })
              .onClick(() => {
                this.resetDrill();
              })
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(C_CARD)
        .borderRadius(12)
        .border({ width: 1, color: C_LINE })
      }
    }
    .width('100%')
  }

  @Builder
  TipCard(item: TipItem, isDaily: boolean) {
    Column({ space: 8 }) {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Text(isDaily ? '今日技巧' : item.domainLabel)
            .fontSize(10)
            .fontColor(isDaily ? C_AMBER : C_PRIMARY)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(isDaily ? C_AMBER_SOFT : C_PRIMARY_SOFT)
            .borderRadius(8)
          Text(item.level)
            .fontSize(10)
            .fontColor(C_SUB)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor('#EFEAE0')
            .borderRadius(8)
          if (isDaily && this.domain.length > 0) {
            Text(item.domainLabel)
              .fontSize(10)
              .fontColor(C_PRIMARY)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(8)
          }
          if (this.isRead(item)) {
            Text('已读')
              .fontSize(10)
              .fontColor(C_SUB)
          }
          if (this.isMastered(item)) {
            Text('已掌握')
              .fontSize(10)
              .fontColor(C_PRIMARY)
          }
          Blank()
          Text(this.expandedId === item.id ? '收起 ▲' : '展开详解 ▼')
            .fontSize(11)
            .fontColor(C_SUB)
        }
        .width('100%')

        Text(item.title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
          .width('100%')

        Text(item.principle)
          .fontSize(13)
          .lineHeight(19)
          .fontColor(C_SUB)
          .width('100%')

        Column({ space: 4 }) {
          Text(`❌ ${item.wrong}`)
            .fontSize(13)
            .lineHeight(19)
            .fontColor(C_DANGER)
            .width('100%')
          Text(`✅ ${item.right}`)
            .fontSize(13)
            .lineHeight(19)
            .fontColor(C_PRIMARY)
            .fontWeight(FontWeight.Medium)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(isDaily ? '#FBF4E8' : '#F3F8F5')
        .borderRadius(10)
      }
      .width('100%')
      .onClick(() => {
        this.toggleItem(item);
      })

      if (this.expandedId === item.id) {
        this.TipDetail(item)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: this.expandedId === item.id ? C_PRIMARY : C_LINE })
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
        Text('英语使用技巧')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        if (this.loggedIn) {
          Text('AI 造句')
            .fontSize(12)
            .fontColor(C_AMBER)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor(C_AMBER_SOFT)
            .borderRadius(12)
            .onClick(() => {
              router.pushUrl({ url: 'pages/PracticePage' });
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 6 })

      if (!this.loggedIn) {
        Column({ space: 12 }) {
          Text('登录后查看技巧库')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Text('60 条人工审校的英语使用技巧，覆盖词汇搭配、语法避坑、写作、口语、阅读、应试与跨文化；每天 30 秒学一条，还能做微练习巩固。')
            .fontSize(13)
            .lineHeight(20)
            .fontColor(C_SUB)
            .textAlign(TextAlign.Center)
          Button('去登录')
            .width(160)
            .height(42)
            .fontSize(15)
            .backgroundColor(C_PRIMARY)
            .fontColor(Color.White)
            .onClick(() => {
              router.pushUrl({ url: 'pages/LoginPage' });
            })
        }
        .width('100%')
        .padding({ left: 32, right: 32, top: 70 })
      } else {
        Scroll() {
          Column({ space: 12 }) {
            Scroll() {
              Row({ space: 8 }) {
                ForEach(DOMAIN_OPTIONS, (opt: DomainOption) => {
                  this.DomainChip(opt)
                }, (opt: DomainOption) => opt.key.length > 0 ? opt.key : 'all')
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(LEVEL_OPTIONS, (lv: string) => {
                Column() {
                  this.LevelChip(lv)
                }
                .margin({ right: 8, bottom: 4 })
              }, (lv: string) => lv.length > 0 ? lv : 'all-level')
            }
            .width('100%')

            Row({ space: 8 }) {
              Text(this.loading
                ? '正在加载技巧…'
                : (this.totalCount > 0
                  ? `共 ${this.totalCount} 条技巧 · 每批展示 ${this.items.length} 条`
                  : '暂无可展示技巧'))
                .fontSize(11)
                .fontColor(C_SUB)
                .layoutWeight(1)
              Button(this.loading ? '加载中…' : '换一批')
                .height(30)
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(15)
                .padding({ left: 14, right: 14, top: 0, bottom: 0 })
                .enabled(!this.loading && this.totalCount > 0)
                .onClick(() => {
                  this.takeBatch();
                })
            }
            .width('100%')

            if (this.daily !== null) {
              this.TipCard(this.daily, true)
            }

            if (this.loading && this.items.length === 0) {
              Text('正在加载技巧清单…')
                .fontSize(13)
                .fontColor(C_SUB)
                .width('100%')
                .padding(20)
            }

            if (this.error.length > 0) {
              Column({ space: 8 }) {
                Text(this.error)
                  .fontSize(12)
                  .fontColor(C_DANGER)
                  .width('100%')
                Button('重试')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor(C_PRIMARY)
                  .fontColor(Color.White)
                  .onClick(() => {
                    this.retry();
                  })
              }
              .width('100%')
              .padding(12)
              .backgroundColor('#F6DEDB')
              .borderRadius(12)
            }

            ForEach(this.items, (item: TipItem) => {
              if (this.daily === null || item.id !== this.daily.id) {
                this.TipCard(item, false)
              }
            }, (item: TipItem) => `${item.id}`)

            if (!this.loading && this.error.length === 0 && this.items.length === 0) {
              Text('这个筛选下暂时没有技巧，换一个分类或水平试试。')
                .fontSize(13)
                .fontColor(C_SUB)
                .width('100%')
                .padding(20)
            }

            if (!this.loading && this.totalCount > 0) {
              Button('换一批')
                .width('100%')
                .height(40)
                .fontSize(13)
                .backgroundColor(C_PRIMARY_SOFT)
                .fontColor(C_PRIMARY)
                .enabled(!this.loading)
                .onClick(() => {
                  this.takeBatch();
                })
            }

            Text('技巧为人工审校内容；学会后可以点右上角「AI 造句」，用刚学的表达自己写一句，让 AI 逐项批改。')
              .fontSize(11)
              .lineHeight(17)
              .fontColor(C_SUB)
              .width('100%')
            Text('')
              .height(10)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 6 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
