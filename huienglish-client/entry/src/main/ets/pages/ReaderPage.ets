import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DictStore } from '../core/dict/DictStore';
import { stripPunctuation } from '../core/dict/Lemmatizer';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { WordEntry } from '../core/model/Types';
import { ApiClient, ArticleDetail } from '../core/http/ApiClient';

interface Token {
  display: string;
  word: string;
}

interface ReaderParams {
  id?: number;
}

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

const SAMPLE_TITLE: string = 'The Habit of Reading';
const SAMPLE_META: string = 'CEFR B1 · 约 180 词 · 内置示例文章';
const SAMPLE_PARAGRAPHS: string[] = [
  'Reading every day is a simple habit that brings many benefits. When you open a book, you not only obtain new information but also maintain your focus for a longer time. Many successful people describe reading as an essential part of their daily routine.',
  'A good way to build the habit is to decide on a fixed time. Perhaps you can read for fifteen minutes before sleep, or read on public transport. If the material is interesting, you will find it easier to keep going and less likely to feel distracted.',
  'Do not worry if you cannot understand every word. Try to predict the meaning from the context, and look it up only when it appears again. This strategy helps you develop a larger vision of the language and improves your long-term retention of vocabulary.',
  'In conclusion, reading is a powerful tool for language learners. It can attract your attention, support your memory, and gradually reduce the effort you need to learn new words.'
];

@Entry
@Component
struct ReaderPage {
  @State articleId: number = 0;
  @State title: string = SAMPLE_TITLE;
  @State meta: string = SAMPLE_META;
  @State paragraphs: string[] = SAMPLE_PARAGRAPHS;
  @State translation: string[] = [];
  @State showTranslation: boolean = false;
  @State translationVisible: boolean = false;
  @State loading: boolean = false;
  @State translating: boolean = false;
  @State errorMsg: string = '';
  @State translateMsg: string = '';
  @State selected: WordEntry | null = null;
  @State activeWord: string = '';
  @State contextSentence: string = '';
  @State added: boolean = false;
  private ctx: common.UIAbilityContext | null = null;
  private dict: DictStore = DictStore.get();
  private studyStart: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.studyStart = Date.now();
    if (!this.dict.isLoaded()) {
      this.dict.load(this.ctx);
    }
    const params: ReaderParams | undefined = router.getParams() as ReaderParams | undefined;
    if (params !== undefined && params !== null && params.id !== undefined && params.id > 0) {
      this.articleId = params.id;
      this.loadArticle();
    } else {
      this.title = SAMPLE_TITLE;
      this.meta = SAMPLE_META;
      this.paragraphs = SAMPLE_PARAGRAPHS;
      this.translation = [];
      this.showTranslation = false;
    }
  }

  onPageShow(): void {
    this.studyStart = Date.now();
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

  private async loadArticle(): Promise<void> {
    this.loading = true;
    this.errorMsg = '';
    try {
      const d: ArticleDetail = await ApiClient.getArticle(this.articleId);
      this.title = d.title;
      this.paragraphs = d.paragraphs.length > 0 ? d.paragraphs : SAMPLE_PARAGRAPHS;
      this.translation = d.translationParagraphs;
      this.showTranslation = false;
      const source: string = d.articleSource === 'ai' ? 'AI 生成' : '内置/导入';
      const model: string = d.modelName.length > 0 ? ` · ${d.modelName}` : '';
      this.meta = `CEFR ${d.cefrLevel} · 约 ${d.wordCount} 词 · 约 ${d.estimatedMinutes} 分钟 · ${source}${model}`;
    } catch (e) {
      const err: Error = e as Error;
      this.errorMsg = err.message !== undefined && err.message.length > 0 ? err.message : '文章加载失败';
      this.paragraphs = [];
    } finally {
      this.loading = false;
    }
  }

  private async toggleTranslate(): Promise<void> {
    if (this.showTranslation) {
      this.showTranslation = false;
      return;
    }
    if (this.translation.length > 0) {
      this.showTranslation = true;
      return;
    }
    if (this.articleId <= 0) {
      promptAction.showToast({ message: '示例文章暂不支持全文翻译，请从文章列表打开你的文章' });
      return;
    }
    if (this.translating) {
      return;
    }
    this.translating = true;
    this.translateMsg = '正在翻译全文...';
    try {
      const result = await ApiClient.translateArticle(this.articleId);
      this.translation = result.translationParagraphs;
      this.showTranslation = true;
      this.translateMsg = '';
      if (!result.cached && this.ctx !== null) {
        await VocabStore.bumpDailyCounter(this.ctx, 'translate_count', 1);
      }
    } catch (e) {
      const err: Error = e as Error;
      this.translateMsg = `翻译失败：${err.message !== undefined ? err.message : '请稍后重试'}`;
    } finally {
      this.translating = false;
    }
  }

  private translationAt(index: number): string {
    return index >= 0 && index < this.translation.length ? this.translation[index] : '';
  }

  private tokenize(paragraph: string): Token[] {
    const parts: string[] = paragraph.split(/\s+/);
    const tokens: Token[] = [];
    for (const part of parts) {
      const word: string = stripPunctuation(part);
      tokens.push({ display: part, word: word });
    }
    return tokens;
  }

  private clearSelection(): void {
    this.selected = null;
    this.activeWord = '';
    this.contextSentence = '';
    this.added = false;
  }

  private dismissSelection(): void {
    if (this.selected !== null || this.activeWord.length > 0) {
      this.clearSelection();
    }
  }

  /** 正文与例句共用：被点击词（归一为小写词形）高亮 */
  private isHighlighted(token: Token): boolean {
    return this.activeWord.length > 0 && token.word.toLowerCase() === this.activeWord;
  }

  /** 例句中除当前点击词形外，同时高亮词条原形/拼写，便于定位该词 */
  private isExampleHighlighted(token: Token): boolean {
    if (this.isHighlighted(token)) {
      return true;
    }
    if (this.selected === null) {
      return false;
    }
    const w: string = token.word.toLowerCase();
    if (w.length === 0) {
      return false;
    }
    if (w === this.selected.spelling.toLowerCase()) {
      return true;
    }
    return this.selected.lemma.length > 0 && w === this.selected.lemma.toLowerCase();
  }

  private onTapToken(token: Token, paragraph: string): void {
    if (token.word.length === 0) {
      // 点到标点/空白：取消高亮与词卡
      this.clearSelection();
      return;
    }
    const key: string = token.word.toLowerCase();
    // 再次点击当前高亮词：取消高亮并关闭词卡
    if (this.selected !== null && this.activeWord === key) {
      this.clearSelection();
      return;
    }
    const hit: WordEntry | null = this.dict.lookup(token.word);
    if (hit === null) {
      promptAction.showToast({ message: `词库暂未收录：${token.word}` });
      return;
    }
    if (this.ctx !== null) {
      VocabStore.bumpDailyCounter(this.ctx, 'word_click_count', 1);
    }
    this.selected = hit;
    this.activeWord = key;
    this.contextSentence = paragraph;
    this.added = false;
  }

  private async addSelected(): Promise<void> {
    if (this.ctx === null || this.selected === null) {
      return;
    }
    const wordId: number = this.selected.id;
    const ok: boolean = await VocabStore.addWord(this.ctx, wordId, 'reading', this.contextSentence);
    this.added = true;
    if (ok) {
      SyncStore.syncSoon(this.ctx);
    }
    promptAction.showToast({ message: ok ? '已加入生词本' : '这个词已经在生词本里了' });
  }

  private translateButtonLabel(): string {
    if (this.translating) {
      return '翻译中...';
    }
    if (this.showTranslation) {
      return '收起译文';
    }
    return this.translation.length > 0 ? '显示译文' : '全文翻译';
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
        Text('阅读')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('点单词查词')
          .fontSize(12)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 8 })
      .onClick(() => {
        this.dismissSelection();
      })

      if (this.loading) {
        Column({ space: 10 }) {
          Text('文章加载中...')
            .fontSize(14)
            .fontColor(C_SUB)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }

      if (!this.loading && this.errorMsg.length > 0) {
        Column({ space: 12 }) {
          Text(this.errorMsg)
            .fontSize(14)
            .fontColor('#9B3B2E')
            .textAlign(TextAlign.Center)
            .padding(14)
            .width('100%')
            .backgroundColor('#F6DEDB')
            .borderRadius(12)
          Button('重试')
            .height(42)
            .backgroundColor(C_PRIMARY)
            .fontColor(Color.White)
            .onClick(() => {
              this.loadArticle();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 18, right: 18 })
      }

      if (!this.loading && this.errorMsg.length === 0) {
        Scroll() {
          Column({ space: 14 }) {
            Text(this.title)
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
              .width('100%')
              .onClick(() => {
                this.dismissSelection();
              })
            Text(this.meta)
              .fontSize(12)
              .fontColor(C_SUB)
              .width('100%')
              .onClick(() => {
                this.dismissSelection();
              })

            Row({ space: 10 }) {
              Button(this.translateButtonLabel())
                .height(38)
                .layoutWeight(1)
                .backgroundColor(this.showTranslation ? C_PRIMARY_SOFT : C_PRIMARY)
                .fontColor(this.showTranslation ? C_PRIMARY : Color.White)
                .fontSize(14)
                .enabled(!this.translating)
                .onClick(() => {
                  this.toggleTranslate();
                })
              if (this.articleId > 0) {
                Button('返回文章列表')
                  .height(38)
                  .layoutWeight(1)
                  .backgroundColor('#F7E7D2')
                  .fontColor(C_AMBER)
                  .fontSize(14)
                  .onClick(() => {
                    router.back();
                  })
              }
            }
            .width('100%')

            if (this.translateMsg.length > 0) {
              Text(this.translateMsg)
                .fontSize(12)
                .fontColor(C_AMBER)
                .width('100%')
            }

            ForEach(this.paragraphs, (paragraph: string, index: number) => {
              Column({ space: 6 }) {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.tokenize(paragraph), (token: Token) => {
                    Text(token.display)
                      .fontSize(18)
                      .lineHeight(30)
                      .fontColor(this.isHighlighted(token) ? C_PRIMARY : C_INK)
                      .fontWeight(this.isHighlighted(token) ? FontWeight.Bold : FontWeight.Normal)
                      .backgroundColor(this.isHighlighted(token) ? C_PRIMARY_SOFT : Color.Transparent)
                      .borderRadius(4)
                      .padding({ left: 2, right: 2 })
                      .margin({ right: 4, bottom: 2 })
                      .onClick(() => {
                        this.onTapToken(token, paragraph);
                      })
                  }, (token: Token, i: number) => `${index}-${i}-${token.display}`)
                }
                .width('100%')

                if (this.showTranslation && this.translationAt(index).length > 0) {
                  Text(this.translationAt(index))
                    .fontSize(15)
                    .lineHeight(25)
                    .fontColor(C_SUB)
                    .width('100%')
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .backgroundColor('#F1EADF')
                    .borderRadius(8)
                    .onClick(() => {
                      this.dismissSelection();
                    })
                }
              }
              .width('100%')
            }, (paragraph: string, index: number) => `${index}`)

            Text('')
              .height(140)
              .width('100%')
              .onClick(() => {
                this.dismissSelection();
              })
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: 6 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .width('100%')
      }

      if (this.selected !== null) {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.selected.spelling)
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
            Text(this.selected.phoneticUk)
              .fontSize(13)
              .fontColor(C_SUB)
            Blank()
            Text('🔊')
              .fontSize(22)
              .onClick(() => {
                Pronouncer.speak(this.selected!.spelling, 'en-GB');
              })
            Text('关闭')
              .fontSize(13)
              .fontColor(C_SUB)
              .onClick(() => {
                this.clearSelection();
              })
          }
          .width('100%')

          Text(this.selected.meaningZh)
            .fontSize(16)
            .fontColor(C_INK)
            .width('100%')

          if (this.selected.example.length > 0) {
            Column({ space: 4 }) {
              Text('例句（点单词可继续查词，点空白处取消高亮）')
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.tokenize(this.selected.example), (token: Token, i: number) => {
                  Text(token.display)
                    .fontSize(14)
                    .lineHeight(22)
                    .fontColor(this.isExampleHighlighted(token) ? C_PRIMARY : C_SUB)
                    .fontWeight(this.isExampleHighlighted(token) ? FontWeight.Bold : FontWeight.Normal)
                    .backgroundColor(this.isExampleHighlighted(token) ? C_PRIMARY_SOFT : Color.Transparent)
                    .borderRadius(4)
                    .padding({ left: 2, right: 2 })
                    .margin({ right: 4, bottom: 2 })
                    .onClick(() => {
                      this.onTapToken(token, this.selected!.example);
                    })
                }, (token: Token, i: number) => `ex-${token.display}-${i}`)
              }
              .width('100%')
            }
            .width('100%')
          }

          Button(this.added ? '已加入生词本' : '加入生词本')
            .width('100%')
            .height(42)
            .backgroundColor(this.added ? '#C9D3CF' : C_AMBER)
            .fontColor(Color.White)
            .onClick(() => {
              if (!this.added) {
                this.addSelected();
              }
            })
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 14, bottom: 20 })
        .backgroundColor(C_CARD)
        .borderRadius({ topLeft: 18, topRight: 18 })
        .border({ width: 1, color: C_LINE })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
