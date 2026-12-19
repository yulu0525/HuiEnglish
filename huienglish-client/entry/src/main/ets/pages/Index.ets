import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DictStore } from '../core/dict/DictStore';
import { VocabStore } from '../core/db/VocabStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { ApiClient, ArticleSummary, ArticleUpdateRequest, TipItem } from '../core/http/ApiClient';
import { SyncStore } from '../core/sync/SyncStore';
import { DailyStatRow, Sm2Result, VocabStats, VocabView, WordEntry } from '../core/model/Types';
import { AiWorkspaceView } from './AiWorkspacePage';

interface HomeDetailParams {
  wordId: number;
  /** 浏览来源：决定详情页左右滑动时上一个 / 下一个词的顺序 */
  source?: string;
}

const DAILY_PREFS: string = 'huienglish_daily';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_NAV_IDLE: string = '#8A9791';
const C_NAV_PILL: string = '#E7F1ED';

@Entry
@Component
struct Index {
  @State currentTab: number = 0;
  @State dailyWord: WordEntry | null = null;
  @State stats: VocabStats = { total: 0, learning: 0, mastered: 0, dueToday: 0 };
  @State todayStat: DailyStatRow = {
    statDate: '', newWordCount: 0, reviewWordCount: 0, correctWordCount: 0, durationSeconds: 0,
    wordClickCount: 0, aiExampleCount: 0, aiArticleCount: 0, translateCount: 0,
    tipReadCount: 0, practiceCount: 0, practiceCorrectCount: 0
  };
  @State vocabList: VocabView[] = [];
  @State searchText: string = '';
  @State searchResult: WordEntry | null = null;
  @State searchMiss: boolean = false;
  @State loggedIn: boolean = false;
  @State userLabel: string = '';
  @State dailyTip: TipItem | null = null;
  @State articles: ArticleSummary[] = [];
  @State articlesLoading: boolean = false;
  @State articleError: string = '';
  @State showHiddenArticles: boolean = false;
  /** AI 工作台刷新信号：从记录 / 主题详情返回首页时自增，触发当前 AI 页重新拉取 */
  @State aiRefreshTick: number = 0;
  private ctx: common.UIAbilityContext | null = null;
  private dict: DictStore = DictStore.get();
  private tabsController: TabsController = new TabsController();
  private studyStart: number = 0;
  /** 当日“每日一词”已点击“换一个”的次数 */
  private dailyOffset: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    if (!this.dict.isLoaded()) {
      this.dict.load(this.ctx);
    }
    this.initDaily();
    this.syncLoginState();
  }

  /** 读取当日已换过的每日一词偏移（跨天自动归零），再刷新本地数据 */
  private async initDaily(): Promise<void> {
    if (this.ctx !== null) {
      try {
        const prefs: preferences.Preferences = await preferences.getPreferences(this.ctx, DAILY_PREFS);
        const savedDay: number = (await prefs.get('offsetDay', 0)) as number;
        const savedOffset: number = (await prefs.get('offset', 0)) as number;
        const today: number = Math.floor(Date.now() / 86400000);
        if (savedDay === today && savedOffset > 0) {
          this.dailyOffset = savedOffset;
        } else {
          this.dailyOffset = 0;
        }
      } catch (e) {
        console.warn(`initDaily failed: ${JSON.stringify(e)}`);
      }
    }
    await this.refreshLocal();
  }

  /** 点击“每日一词”加载下一个新词，并记住当日偏移，返回首页不回退 */
  private nextDailyWord(): void {
    if (this.dailyWord === null || this.dict.dailyWordCount() <= 1) {
      return;
    }
    this.dailyOffset += 1;
    const next: WordEntry | null = this.dict.dailyWordByOffset(this.dailyOffset);
    if (next !== null) {
      this.dailyWord = next;
      this.persistDailyOffset();
    }
  }

  private async persistDailyOffset(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const prefs: preferences.Preferences = await preferences.getPreferences(this.ctx, DAILY_PREFS);
      await prefs.put('offsetDay', Math.floor(Date.now() / 86400000));
      await prefs.put('offset', this.dailyOffset);
      await prefs.flush();
    } catch (e) {
      console.warn(`persistDailyOffset failed: ${JSON.stringify(e)}`);
    }
  }

  onPageShow(): void {
    this.studyStart = Date.now();
    this.syncLoginState();
    this.aiRefreshTick += 1;
    this.refreshLocal();
    this.loadArticles();
    this.loadDailyTip();
    if (ApiClient.isLoggedIn() && this.ctx !== null) {
      SyncStore.syncSoon(this.ctx).then(() => {
        this.refreshLocal();
      }).catch((e: Error) => {
        console.warn(`auto sync failed: ${JSON.stringify(e)}`);
      });
    }
  }

  onPageHide(): void {
    this.flushStudy();
  }

  aboutToDisappear(): void {
    this.flushStudy();
  }

  /** 统计停留时长：离开页面或退后台时累加到当日学习时长 */
  private async flushStudy(): Promise<void> {
    if (this.ctx === null || this.studyStart <= 0) {
      return;
    }
    const seconds: number = Math.round((Date.now() - this.studyStart) / 1000);
    this.studyStart = 0;
    await VocabStore.addStudySeconds(this.ctx, seconds);
  }

  private syncLoginState(): void {
    this.loggedIn = ApiClient.isLoggedIn();
    this.userLabel = this.loggedIn ? ApiClient.userLabel() : '';
  }

  private async refreshLocal(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      this.dailyWord = this.dict.dailyWordByOffset(this.dailyOffset);
      this.stats = await VocabStore.stats(this.ctx);
      this.todayStat = await VocabStore.todayStat(this.ctx);
      this.vocabList = await VocabStore.listVocab(this.ctx);
    } catch (e) {
      console.error(`refreshLocal failed: ${JSON.stringify(e)}`);
    }
  }

  private async addDailyWord(): Promise<void> {
    if (this.ctx === null || this.dailyWord === null) {
      return;
    }
    const added: boolean = await VocabStore.addWord(this.ctx, this.dailyWord.id, 'daily_word', '');
    promptAction.showToast({ message: added ? '已加入生词本' : '这个词已经在生词本里了' });
    await this.refreshLocal();
    if (added) {
      SyncStore.syncSoon(this.ctx);
    }
  }

  private async doSearch(): Promise<void> {
    const word: string = this.searchText.trim();
    if (word.length === 0) {
      return;
    }
    const hit: WordEntry | null = this.dict.lookup(word);
    this.searchResult = hit;
    this.searchMiss = hit === null;
  }

  private openDetail(wordId: number, source: string): void {
    const params: HomeDetailParams = { wordId: wordId, source: source };
    router.pushUrl({ url: 'pages/WordDetailPage', params: params });
  }

  private async addSearchWord(): Promise<void> {
    if (this.ctx === null || this.searchResult === null) {
      return;
    }
    const added: boolean = await VocabStore.addWord(this.ctx, this.searchResult.id, 'search', '');
    promptAction.showToast({ message: added ? '已加入生词本' : '这个词已经在生词本里了' });
    await this.refreshLocal();
    if (added) {
      SyncStore.syncSoon(this.ctx);
    }
  }

  private openLogin(): void {
    router.pushUrl({ url: 'pages/LoginPage' });
  }

  private async logout(): Promise<void> {
    await ApiClient.logout();
    this.dailyTip = null;
    this.syncLoginState();
    promptAction.showToast({ message: '已退出登录' });
  }

  /** 首页「今日技巧」：登录后拉取当日一条技巧；未登录或失败时展示入口介绍 */
  private async loadDailyTip(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      this.dailyTip = null;
      return;
    }
    try {
      const res = await ApiClient.getDailyTip();
      this.dailyTip = res.item !== undefined && res.item !== null ? res.item : null;
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`loadDailyTip failed: ${err.message}`);
    }
  }

  build() {
    Column() {
      // 隐藏系统自带 TabBar，改用下方自定义卡片式导航栏，便于统一圆角、阴影与选中胶囊样式
      Tabs({ barPosition: BarPosition.End, index: this.currentTab, controller: this.tabsController }) {
        TabContent() {
          this.TodayTab()
        }

        TabContent() {
          this.VocabTab()
        }

        TabContent() {
          this.ReaderEntryTab()
        }

        TabContent() {
          AiWorkspaceView({
            active: this.currentTab === 3,
            refreshTick: this.aiRefreshTick
          })
        }

        TabContent() {
          this.ProfileTab()
        }
      }
      .barHeight(0)
      .scrollable(true)
      .onChange((index: number) => {
        this.currentTab = index;
      })
      .width('100%')
      .layoutWeight(1)

      this.BottomNav()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }

  @Builder
  BottomNav() {
    Row() {
      this.NavItem(0, '今日', $r('app.media.nav_today'), $r('app.media.nav_today_on'))
      this.NavItem(1, '词汇', $r('app.media.nav_vocab'), $r('app.media.nav_vocab_on'))
      this.NavItem(2, '阅读', $r('app.media.nav_read'), $r('app.media.nav_read_on'))
      this.NavItem(3, 'AI', $r('app.media.nav_ai'), $r('app.media.nav_ai_on'))
      this.NavItem(4, '我的', $r('app.media.nav_mine'), $r('app.media.nav_mine_on'))
    }
    .width('100%')
    .height(68)
    .padding({ left: 10, right: 10, top: 8, bottom: 6 })
    .backgroundColor(C_CARD)
    .borderRadius({ topLeft: 22, topRight: 22 })
    .border({ width: { top: 1 }, color: C_LINE })
    .shadow({ radius: 18, color: '#1A1F2A26', offsetX: 0, offsetY: -4 })
  }

  @Builder
  NavItem(index: number, title: string, icon: Resource, iconOn: Resource) {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.Center }) {
        Row() {
        }
        .width(50)
        .height(30)
        .borderRadius(15)
        .backgroundColor(this.currentTab === index ? C_NAV_PILL : '#00000000')
        .animation({ duration: 180, curve: Curve.EaseOut })

        Image(this.currentTab === index ? iconOn : icon)
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
      }
      .width(50)
      .height(30)

      Text(title)
        .fontSize(11)
        .fontWeight(this.currentTab === index ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(this.currentTab === index ? C_PRIMARY : C_NAV_IDLE)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (this.currentTab !== index) {
        this.currentTab = index;
        this.tabsController.changeIndex(index);
      }
    })
  }

  // ------------------------------------------------------------------ 今日

  @Builder
  TodayTab() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Column({ space: 4 }) {
            Text('慧英语')
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text('读一点，记一点，用出来')
              .fontSize(13)
              .fontColor(C_SUB)
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Text('每日一词 · 换一个 ↻')
            .fontSize(12)
            .fontColor(C_AMBER)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor('#F7E7D2')
            .borderRadius(12)
            .onClick(() => {
              this.nextDailyWord();
            })
        }
        .width('100%')

        if (this.dailyWord !== null) {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(this.dailyWord.spelling)
                .fontSize(30)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
              Text(`[${this.dailyWord.pos}] ${this.dailyWord.cefr}`)
                .fontSize(12)
                .fontColor(C_SUB)
              Blank()
              Text('🔊')
                .fontSize(22)
                .onClick(() => {
                  Pronouncer.speak(this.dailyWord!.spelling, 'en-GB');
                })
            }
            .width('100%')

            Text(`${this.dailyWord.phoneticUk}  ${this.dailyWord.phoneticUs}`)
              .fontSize(13)
              .fontColor(C_SUB)
              .width('100%')

            Text(this.dailyWord.meaningZh)
              .fontSize(17)
              .fontColor(C_INK)
              .width('100%')

            Divider().color(C_LINE)

            Text(this.dailyWord.example)
              .fontSize(15)
              .fontColor(C_INK)
              .width('100%')
            Text(this.dailyWord.exampleZh)
              .fontSize(13)
              .fontColor(C_SUB)
              .width('100%')

            Row({ space: 10 }) {
              Button('听例句')
                .fontSize(14)
                .backgroundColor('#E7F1ED')
                .fontColor(C_PRIMARY)
                .layoutWeight(1)
                .onClick(() => {
                  Pronouncer.speak(this.dailyWord!.example, 'en-US');
                })
              Button('加入生词本')
                .fontSize(14)
                .backgroundColor(C_PRIMARY)
                .fontColor(Color.White)
                .layoutWeight(1)
                .onClick(() => {
                  this.addDailyWord();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        }

        Row({ space: 10 }) {
          this.MetricCard('生词总数', `${this.stats.total}`, C_PRIMARY)
          this.MetricCard('待复习', `${this.stats.dueToday}`, C_AMBER)
          this.MetricCard('已掌握', `${this.stats.mastered}`, C_PRIMARY)
        }
        .width('100%')

        Column({ space: 10 }) {
          Text('今天')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .width('100%')
          Row() {
            Text(`新学 ${this.todayStat.newWordCount} · 复习 ${this.todayStat.reviewWordCount} · 正确 ${this.todayStat.correctWordCount}`)
              .fontSize(14)
              .fontColor(C_SUB)
          }
          .width('100%')

          Button(this.stats.dueToday > 0 ? `开始复习（${this.stats.dueToday}）` : '今日复习已完成')
            .width('100%')
            .height(48)
            .backgroundColor(this.stats.dueToday > 0 ? C_PRIMARY : '#C9D3CF')
            .fontColor(Color.White)
            .fontSize(16)
            .onClick(() => {
              router.pushUrl({ url: 'pages/ReviewPage' });
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        Row({ space: 10 }) {
          Button('学习报表')
            .fontSize(14)
            .backgroundColor('#E7F1ED')
            .fontColor(C_PRIMARY)
            .layoutWeight(1)
            .onClick(() => {
              router.pushUrl({ url: 'pages/ReportPage' });
            })
          Button('AI 写一篇')
            .fontSize(14)
            .backgroundColor('#F7E7D2')
            .fontColor(C_AMBER)
            .layoutWeight(1)
            .onClick(() => {
              router.pushUrl({ url: 'pages/AiArticlePage' });
            })
        }
        .width('100%')

        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('场景词汇')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            Blank()
            Text('按场景分组记单词 ›')
              .fontSize(12)
              .fontColor(C_PRIMARY)
          }
          .width('100%')

          Text('机场出行 · 餐厅点餐 · 医院就医 · 职场办公… AI 生成场景清单与单词分组')
            .fontSize(12)
            .lineHeight(18)
            .fontColor(C_SUB)
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(14)
        .border({ width: 1, color: C_LINE })
        .onClick(() => {
          router.pushUrl({ url: 'pages/ScenePage' });
        })

        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text('今日技巧')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            if (this.dailyTip !== null) {
              Text(`${this.dailyTip!.domainLabel} · ${this.dailyTip!.level}`)
                .fontSize(10)
                .fontColor(C_AMBER)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor('#F7E7D2')
                .borderRadius(8)
            }
            Blank()
            Text('全部技巧 ›')
              .fontSize(12)
              .fontColor(C_PRIMARY)
          }
          .width('100%')

          if (this.dailyTip !== null) {
            Text(this.dailyTip!.title)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
              .width('100%')
            Text(`❌ ${this.dailyTip!.wrong}`)
              .fontSize(12)
              .lineHeight(18)
              .fontColor('#9B3B2E')
              .width('100%')
            Text(`✅ ${this.dailyTip!.right}`)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(C_PRIMARY)
              .fontWeight(FontWeight.Medium)
              .width('100%')
          } else {
            Text('60 条人工审校的英语使用技巧：词汇搭配、语法避坑、写作、口语、阅读、应试与跨文化，每天 30 秒学一条。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor(C_SUB)
              .width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(14)
        .border({ width: 1, color: C_LINE })
        .onClick(() => {
          router.pushUrl({ url: 'pages/TipsPage' });
        })

        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('AI 造句批改')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            Blank()
            Text('用刚学的词写一句 ›')
              .fontSize(12)
              .fontColor(C_PRIMARY)
          }
          .width('100%')

          Text('写一个英文句子，AI 逐项检查语法、搭配、用词与语体，给出评分和更地道的版本')
            .fontSize(12)
            .lineHeight(18)
            .fontColor(C_SUB)
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(14)
        .border({ width: 1, color: C_LINE })
        .onClick(() => {
          router.pushUrl({ url: 'pages/PracticePage' });
        })

        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('单词测评')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            Blank()
            Text('测一测掌握程度 ›')
              .fontSize(12)
              .fontColor(C_PRIMARY)
          }
          .width('100%')

          Text('看英文选中文或看中文选英文，作答后标记掌握 / 模糊 / 忘记；答错或忘记自动加入生词本，可配置每批题量并查看正确率、错词汇总与生词本情况')
            .fontSize(12)
            .lineHeight(18)
            .fontColor(C_SUB)
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(14)
        .border({ width: 1, color: C_LINE })
        .onClick(() => {
          router.pushUrl({ url: 'pages/QuizPage' });
        })

        Text('')
          .height(12)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
  }

  @Builder
  MetricCard(label: string, value: string, color: string) {
    Column({ space: 4 }) {
      Text(value)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
      Text(label)
        .fontSize(12)
        .fontColor(C_SUB)
    }
    .layoutWeight(1)
    .padding({ top: 14, bottom: 14 })
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_LINE })
  }

  // ------------------------------------------------------------------ 词汇

  @Builder
  VocabTab() {
    List({ space: 8 }) {
      // 顶部：标题统计 + 查词 + 次级入口 + 列表区标题，统一随列表滚动，不固定挤压生词列表
      ListItem() {
        Column({ space: 12 }) {
          Row() {
            Column({ space: 2 }) {
              Text('我的生词本')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              Text(`已掌握 ${this.stats.mastered} · 待复习 ${this.stats.dueToday}`)
                .fontSize(12)
                .fontColor(C_SUB)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(`共 ${this.stats.total} 词`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(12)
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)

          Row({ space: 8 }) {
            TextInput({ placeholder: '输入英文单词查词', text: this.searchText })
              .layoutWeight(1)
              .height(44)
              .backgroundColor(C_CARD)
              .borderRadius(12)
              .onChange((value: string) => {
                this.searchText = value;
              })
              .onSubmit(() => {
                this.doSearch();
              })
            Button('查词')
              .height(44)
              .backgroundColor(C_PRIMARY)
              .fontColor(Color.White)
              .onClick(() => {
                this.doSearch();
              })
          }
          .width('100%')

          if (this.searchResult !== null) {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                Text(this.searchResult.spelling)
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C_PRIMARY)
                Text(this.searchResult.phoneticUk)
                  .fontSize(12)
                  .fontColor(C_SUB)
                Blank()
                Text('🔊')
                  .fontSize(20)
                  .onClick(() => {
                    Pronouncer.speak(this.searchResult!.spelling, 'en-GB');
                  })
              }
              .width('100%')

              Text(`[${this.searchResult.pos}] ${this.searchResult.meaningZh}`)
                .fontSize(15)
                .fontColor(C_INK)
                .width('100%')
              Text(`${this.searchResult.syllables} · ${this.searchResult.cefr}`)
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
              Row({ space: 10 }) {
                Button('加入生词本')
                  .height(36)
                  .fontSize(13)
                  .backgroundColor(C_PRIMARY)
                  .fontColor(Color.White)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.addSearchWord();
                  })
                Button('词根 · 例句')
                  .height(36)
                  .fontSize(13)
                  .backgroundColor('#E7F1ED')
                  .fontColor(C_PRIMARY)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.openDetail(this.searchResult!.id, 'all');
                  })
              }
              .width('100%')

              Text('词汇联想：形近词 · 关联词 · 同类词 · 场景词（逐层递进）→')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .width('100%')
                .padding({ top: 2 })
                .onClick(() => {
                  this.openDetail(this.searchResult!.id, 'all');
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(C_CARD)
            .borderRadius(14)
            .border({ width: 1, color: C_LINE })
          }

          if (this.searchMiss) {
            Text('词库中暂未收录该词，可等待内容包更新或直接记录到笔记')
              .fontSize(13)
              .fontColor(C_AMBER)
              .width('100%')
          }

          // 次级入口：轻量并排小卡，不与生词列表争夺视觉重心
          Row({ space: 10 }) {
            this.VocabEntryCard('四六级词库', '四级 · 六级核心词', 'pages/CetListPage')
            this.VocabEntryCard('场景词汇', 'AI 场景清单分组', 'pages/ScenePage')
          }
          .width('100%')

          Row() {
            Text('生词列表')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Blank()
            Text(this.vocabList.length > 0 ? `共 ${this.vocabList.length} 个 · 点击查看详情` : '暂无生词')
              .fontSize(12)
              .fontColor(C_SUB)
          }
          .width('100%')
          .margin({ top: 2 })
        }
        .width('100%')
      }

      if (this.vocabList.length === 0) {
        ListItem() {
          Column({ space: 8 }) {
            Text('生词本还是空的')
              .fontSize(16)
              .fontColor(C_INK)
            Text('在阅读或今日页点点“加入生词本”，生词会出现在这里')
              .fontSize(13)
              .fontColor(C_SUB)
              .textAlign(TextAlign.Center)
              .lineHeight(19)
          }
          .width('100%')
          .padding(24)
          .backgroundColor(C_CARD)
          .borderRadius(14)
          .border({ width: 1, color: C_LINE })
        }
      } else {
        ForEach(this.vocabList, (item: VocabView) => {
          ListItem() {
            Row({ space: 10 }) {
              Column({ space: 4 }) {
                Text(item.word !== null ? item.word.spelling : `#${item.row.wordId}`)
                  .fontSize(17)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_INK)
                Text(item.word !== null ? item.word.meaningZh : '（词库离线，仅保留记录）')
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Column({ space: 2 }) {
                Text(item.row.learnStatus === 'mastered' ? '已掌握' : `第${item.row.reviewCount}次`)
                  .fontSize(11)
                  .fontColor(item.row.learnStatus === 'mastered' ? C_PRIMARY : C_AMBER)
                Text(item.row.dueAt <= Date.now() ? '待复习' : '已排期')
                  .fontSize(11)
                  .fontColor(C_SUB)
              }
              .alignItems(HorizontalAlign.End)
            }
            .width('100%')
            .padding(12)
            .backgroundColor(C_CARD)
            .borderRadius(12)
            .border({ width: 1, color: C_LINE })
            .onClick(() => {
              this.openDetail(item.row.wordId, 'vocab');
            })
          }
        }, (item: VocabView) => `${item.row.id}`)
      }

      // 底部留白，避免最后一条贴住底部导航栏
      ListItem() {
        Row() {
        }
        .width('100%')
        .height(12)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14 })
    .scrollBar(BarState.Off)
  }

  @Builder
  VocabEntryCard(title: string, subtitle: string, url: string) {
    Column({ space: 4 }) {
      Row() {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_INK)
        Blank()
        Text('›')
          .fontSize(16)
          .fontColor(C_PRIMARY)
      }
      .width('100%')

      Text(subtitle)
        .fontSize(11)
        .fontColor(C_SUB)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .layoutWeight(1)
    .padding(12)
    .backgroundColor(C_CARD)
    .borderRadius(12)
    .border({ width: 1, color: C_LINE })
    .onClick(() => {
      router.pushUrl({ url: url });
    })
  }

  // ------------------------------------------------------------------ 文章列表与管理

  private async loadArticles(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      this.articles = [];
      this.articleError = '';
      this.articlesLoading = false;
      return;
    }
    this.articlesLoading = true;
    this.articleError = '';
    try {
      this.articles = await ApiClient.listArticles(this.showHiddenArticles);
    } catch (e) {
      const err: Error = e as Error;
      this.articleError = err.message !== undefined && err.message.length > 0 ? err.message : '加载文章列表失败';
    } finally {
      this.articlesLoading = false;
    }
  }

  private toggleShowHiddenArticles(): void {
    this.showHiddenArticles = !this.showHiddenArticles;
    this.loadArticles();
  }

  private openArticle(id: number): void {
    router.pushUrl({ url: 'pages/ReaderPage', params: { id: id } });
  }

  private async toggleArticlePin(item: ArticleSummary): Promise<void> {
    const req: ArticleUpdateRequest = { pinned: !item.pinned };
    try {
      await ApiClient.updateArticle(item.id, req);
      promptAction.showToast({ message: item.pinned ? '已取消置顶' : '已置顶' });
      await this.loadArticles();
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: `操作失败：${err.message}` });
    }
  }

  private async toggleArticleHidden(item: ArticleSummary): Promise<void> {
    const req: ArticleUpdateRequest = { hidden: !item.hidden };
    try {
      await ApiClient.updateArticle(item.id, req);
      promptAction.showToast({ message: item.hidden ? '已取消隐藏' : '已隐藏，可在「显示隐藏」中查看' });
      await this.loadArticles();
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: `操作失败：${err.message}` });
    }
  }

  private async deleteArticleById(id: number): Promise<void> {
    try {
      await ApiClient.deleteArticle(id);
      promptAction.showToast({ message: '文章已删除' });
      await this.loadArticles();
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: `删除失败：${err.message}` });
    }
  }

  private confirmDeleteArticle(item: ArticleSummary): void {
    AlertDialog.show({
      title: '删除文章',
      message: `确定删除《${item.title}》吗？删除后不可恢复。`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#9B3B2E',
        action: () => {
          this.deleteArticleById(item.id);
        }
      }
    });
  }

  private articleSourceLabel(item: ArticleSummary): string {
    if (item.articleSource === 'ai') {
      return 'AI 生成';
    }
    if (item.articleSource === 'preset') {
      return '内置';
    }
    return '导入';
  }

  private articleMeta(item: ArticleSummary): string {
    const model: string = item.modelName.length > 0 ? ` · ${item.modelName}` : '';
    const trans: string = item.hasTranslation ? ' · 已翻译' : '';
    return `CEFR ${item.cefrLevel} · ${item.wordCount} 词 · 约 ${item.estimatedMinutes} 分钟 · ${this.articleSourceLabel(item)}${model}${trans}`;
  }

  private articleDate(value: string): string {
    if (value === undefined || value === null || value.length < 10) {
      return '';
    }
    return value.substring(0, 10);
  }

  // ------------------------------------------------------------------ 阅读入口

  @Builder
  ReaderEntryTab() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('阅读')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        if (this.loggedIn) {
          Text(this.showHiddenArticles ? '隐藏文章中' : '显示隐藏')
            .fontSize(12)
            .fontColor(this.showHiddenArticles ? Color.White : C_AMBER)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .backgroundColor(this.showHiddenArticles ? C_PRIMARY : '#F7E7D2')
            .borderRadius(15)
            .onClick(() => {
              this.toggleShowHiddenArticles();
            })
        }
      }
      .width('100%')

      Row({ space: 10 }) {
        Button('AI 生成文章')
          .layoutWeight(1)
          .height(42)
          .backgroundColor(C_PRIMARY)
          .fontColor(Color.White)
          .fontSize(15)
          .onClick(() => {
            router.pushUrl({ url: 'pages/AiArticlePage' });
          })
        Button('示例阅读')
          .height(42)
          .backgroundColor('#F7E7D2')
          .fontColor(C_AMBER)
          .fontSize(14)
          .onClick(() => {
            router.pushUrl({ url: 'pages/ReaderPage' });
          })
      }
      .width('100%')

      if (!this.loggedIn) {
        Column({ space: 10 }) {
          Text('文章列表')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
            .width('100%')
          Text('登录后即可查看你的文章列表。AI 生成的每篇文章都会自动保存到服务端，更新或重装应用也不会丢失。')
            .fontSize(13)
            .lineHeight(20)
            .fontColor(C_SUB)
            .width('100%')
          Button('去登录')
            .width('100%')
            .height(42)
            .backgroundColor(C_PRIMARY)
            .fontColor(Color.White)
            .onClick(() => {
              router.pushUrl({ url: 'pages/LoginPage' });
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })
      } else {
        if (this.articlesLoading && this.articles.length === 0) {
          Text('文章加载中...')
            .fontSize(13)
            .fontColor(C_SUB)
            .padding({ top: 20, bottom: 20 })
        } else if (this.articleError.length > 0) {
          Column({ space: 8 }) {
            Text(this.articleError)
              .fontSize(13)
              .fontColor('#9B3B2E')
              .width('100%')
            Button('重试')
              .height(38)
              .backgroundColor(C_PRIMARY)
              .fontColor(Color.White)
              .onClick(() => {
                this.loadArticles();
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#F6DEDB')
          .borderRadius(12)
        } else if (this.articles.length === 0) {
          Column({ space: 8 }) {
            Text(this.showHiddenArticles ? '没有文章（包含隐藏文章）' : '还没有文章')
              .fontSize(15)
              .fontColor(C_INK)
              .width('100%')
            Text(this.showHiddenArticles ? '点击上方「隐藏文章中」可切回仅看未隐藏文章。' : '点击「AI 生成文章」，生成完成后会自动保存到这里的文章列表。')
              .fontSize(13)
              .lineHeight(20)
              .fontColor(C_SUB)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        } else {
          List({ space: 10 }) {
            ForEach(this.articles, (item: ArticleSummary) => {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 6 }) {
                    if (item.pinned) {
                      Text('置顶')
                        .fontSize(10)
                        .fontColor(C_AMBER)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor('#F7E7D2')
                        .borderRadius(6)
                    }
                    if (item.hidden) {
                      Text('已隐藏')
                        .fontSize(10)
                        .fontColor(C_SUB)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor('#EFEAE1')
                        .borderRadius(6)
                    }
                    Text(item.title)
                      .fontSize(16)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(C_INK)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                      .onClick(() => {
                        this.openArticle(item.id);
                      })
                  }
                  .width('100%')

                  Text(this.articleMeta(item))
                    .fontSize(11)
                    .lineHeight(17)
                    .fontColor(C_SUB)
                    .width('100%')

                  Row({ space: 8 }) {
                    Text(this.articleDate(item.createdAt))
                      .fontSize(11)
                      .fontColor(C_SUB)
                    Blank()
                    Text(item.pinned ? '取消置顶' : '置顶')
                      .fontSize(12)
                      .fontColor(C_AMBER)
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .backgroundColor('#F7E7D2')
                      .borderRadius(8)
                      .onClick(() => {
                        this.toggleArticlePin(item);
                      })
                    Text(item.hidden ? '取消隐藏' : '隐藏')
                      .fontSize(12)
                      .fontColor(C_SUB)
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .backgroundColor('#EFEAE1')
                      .borderRadius(8)
                      .onClick(() => {
                        this.toggleArticleHidden(item);
                      })
                    Text('删除')
                      .fontSize(12)
                      .fontColor('#9B3B2E')
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .backgroundColor('#F6DEDB')
                      .borderRadius(8)
                      .onClick(() => {
                        this.confirmDeleteArticle(item);
                      })
                    Text('阅读 ›')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Color.White)
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .backgroundColor(C_PRIMARY)
                      .borderRadius(8)
                      .onClick(() => {
                        this.openArticle(item.id);
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(14)
                .backgroundColor(C_CARD)
                .borderRadius(14)
                .border({ width: 1, color: C_LINE })
              }
            }, (item: ArticleSummary) => `${item.id}-${item.pinned}-${item.hidden}-${item.hasTranslation}`)
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14 })
  }

  // ------------------------------------------------------------------ 我的

  @Builder
  ProfileTab() {
    Scroll() {
      Column({ space: 14 }) {
        Text('我的')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
          .width('100%')

        Column({ space: 12 }) {
          if (this.loggedIn) {
            Row({ space: 12 }) {
              Text('慧')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .width(48)
                .height(48)
                .textAlign(TextAlign.Center)
                .backgroundColor(C_PRIMARY)
                .borderRadius(24)
              Column({ space: 4 }) {
                Text(this.userLabel.length > 0 ? this.userLabel : '已登录')
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_INK)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('学习记录与 AI 额度已绑定当前账号')
                  .fontSize(12)
                  .fontColor(C_SUB)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')

            Button('退出登录')
              .width('100%')
              .height(42)
              .backgroundColor('#F1EDE4')
              .fontColor(C_INK)
              .borderRadius(12)
              .onClick(() => {
                this.logout();
              })
          } else {
            Row({ space: 12 }) {
              Text('慧')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
                .width(48)
                .height(48)
                .textAlign(TextAlign.Center)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(24)
              Column({ space: 4 }) {
                Text('未登录')
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_INK)
                Text('登录后同步生词本、学习报表与 AI 生成额度')
                  .fontSize(12)
                  .fontColor(C_SUB)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')

            Button('登录 / 注册')
              .width('100%')
              .height(46)
              .fontSize(16)
              .fontColor(Color.White)
              .backgroundColor(C_PRIMARY)
              .borderRadius(14)
              .onClick(() => {
                this.openLogin();
              })

            Row({ space: 8 }) {
              Text('密码')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(12)
              Text('短信验证码')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(12)
              Text('华为账号')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(12)
            }
            .width('100%')

            Text('未登录也可以离线背词和复习，登录后数据可同步到云端。')
              .fontSize(11)
              .fontColor(C_SUB)
              .width('100%')
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        Column({ space: 8 }) {
          Text('数据与同步')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
            .width('100%')
          Row() {
            Text('离线词库')
              .fontSize(13)
              .fontColor(C_SUB)
            Blank()
            Text(`${this.dict.count()} 词 · 内置样本`)
              .fontSize(13)
              .fontColor(C_INK)
          }
          .width('100%')
          Row() {
            Text('离线数据')
              .fontSize(13)
              .fontColor(C_SUB)
            Blank()
            Text('生词本 / 复习记录 / 日统计 已存本地')
              .fontSize(12)
              .fontColor(C_INK)
          }
          .width('100%')
          Row() {
            Text('服务端地址')
              .fontSize(13)
              .fontColor(C_SUB)
            Blank()
            Text(ApiClient.baseUrl)
              .fontSize(12)
              .fontColor(C_INK)
          }
          .width('100%')
          Text('服务端地址可在 core/http/ApiClient.ets 中修改为你的局域网 IP 或正式域名。')
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        Column({ space: 8 }) {
          Text('学习报表')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
            .width('100%')
          Button('查看今日 / 本周 / 本月 / 全年')
            .width('100%')
            .height(42)
            .backgroundColor('#E7F1ED')
            .fontColor(C_PRIMARY)
            .onClick(() => {
              router.pushUrl({ url: 'pages/ReportPage' });
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        Text('慧英语 v1.0.0 · com.hx.huixienglish')
          .fontSize(11)
          .fontColor(C_SUB)
        Text('')
          .height(12)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
  }
}
