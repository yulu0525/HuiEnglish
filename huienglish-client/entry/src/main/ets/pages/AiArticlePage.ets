import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ApiClient, AiArticleRequest } from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

const LEVELS: string[] = ['A2', 'B1', 'B2', 'C1'];

@Entry
@Component
struct AiArticlePage {
  @State topic: string = 'A morning in my city';
  @State levelIndex: number = 1;
  @State wordCount: number = 250;
  @State content: string = '';
  @State generating: boolean = false;
  @State meta: string = '';
  @State errorMsg: string = '';
  @State articleId: number = 0;
  private ctx: common.UIAbilityContext | null = null;
  private studyStart: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.studyStart = Date.now();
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

  private async generate(): Promise<void> {
    if (this.topic.trim().length === 0) {
      promptAction.showToast({ message: '请填写主题' });
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.errorMsg = '请先在「我的」里登录后再使用 AI 生成';
      return;
    }
    this.content = '';
    this.errorMsg = '';
    this.articleId = 0;
    this.meta = '正在连接模型...';
    this.generating = true;
    const req: AiArticleRequest = {
      scene: 'article',
      topic: this.topic.trim(),
      prompt: '',
      cefrLevel: LEVELS[this.levelIndex],
      wordCount: this.wordCount,
      words: []
    };
    await ApiClient.streamAi(req, (text: string) => {
      this.meta = `生成中... 已收到 ${this.content.length} 字符`;
      this.content += text;
    }, (model: string, chars: number, articleId: number) => {
      this.articleId = articleId;
      this.meta = articleId > 0
        ? `完成并已保存到文章列表 · 模型 ${model} · ${chars} 字符`
        : `完成 · 模型 ${model} · ${chars} 字符`;
      this.generating = false;
      if (articleId > 0) {
        const ctx: common.Context | null = this.ctx !== null ? this.ctx : (getContext(this) as common.UIAbilityContext);
        VocabStore.bumpDailyCounter(ctx, 'ai_article_count', 1);
      }
    }, (code: number, message: string) => {
      this.errorMsg = `生成失败（${code}）：${message}`;
      this.meta = '';
      this.generating = false;
    });
    this.generating = false;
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
        Text('AI 生成文章')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('服务端模型 + 用户额度')
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 6 })

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 10 }) {
            Text('主题')
              .fontSize(13)
              .fontColor(C_SUB)
              .width('100%')
            TextInput({ placeholder: '例如：A morning in my city', text: this.topic })
              .height(44)
              .backgroundColor(C_BG)
              .borderRadius(10)
              .onChange((value: string) => {
                this.topic = value;
              })

            Text(`CEFR 等级：${LEVELS[this.levelIndex]}`)
              .fontSize(13)
              .fontColor(C_SUB)
              .width('100%')
            Row({ space: 8 }) {
              ForEach(LEVELS, (level: string, index: number) => {
                Text(level)
                  .fontSize(14)
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                  .height(36)
                  .fontColor(this.levelIndex === index ? Color.White : C_INK)
                  .backgroundColor(this.levelIndex === index ? C_PRIMARY : C_BG)
                  .borderRadius(10)
                  .border({ width: 1, color: C_LINE })
                  .onClick(() => {
                    this.levelIndex = index;
                  })
              }, (level: string) => level)
            }
            .width('100%')

            Text(`目标字数：约 ${this.wordCount} 词`)
              .fontSize(13)
              .fontColor(C_SUB)
              .width('100%')
            Slider({
              value: this.wordCount,
              min: 100,
              max: 600,
              step: 50,
              style: SliderStyle.OutSet
            })
              .selectedColor(C_PRIMARY)
              .onChange((value: number) => {
                this.wordCount = Math.round(value);
              })

            Button(this.generating ? '生成中...' : '开始生成')
              .width('100%')
              .height(46)
              .backgroundColor(this.generating ? '#C9D3CF' : C_PRIMARY)
              .fontColor(Color.White)
              .fontSize(16)
              .enabled(!this.generating)
              .onClick(() => {
                this.generate();
              })
            Text('生成内容由服务端按额度校验后流式返回，释义与音标仍由本地词库反查，不由模型编造。')
              .fontSize(11)
              .fontColor(C_SUB)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          if (this.meta.length > 0) {
            Text(this.meta)
              .fontSize(12)
              .fontColor(C_AMBER)
              .width('100%')
          }
          if (this.errorMsg.length > 0) {
            Text(this.errorMsg)
              .fontSize(13)
              .fontColor('#9B3B2E')
              .width('100%')
              .padding(12)
              .backgroundColor('#F6DEDB')
              .borderRadius(10)
          }
          if (this.content.length > 0) {
            Column({ space: 8 }) {
              Text('生成结果')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
                .width('100%')
              Text(this.content)
                .fontSize(17)
                .lineHeight(28)
                .fontColor(C_INK)
                .width('100%')
              if (this.articleId > 0) {
                Row({ space: 10 }) {
                  Button('立即阅读')
                    .layoutWeight(1)
                    .height(42)
                    .backgroundColor(C_PRIMARY)
                    .fontColor(Color.White)
                    .onClick(() => {
                      router.pushUrl({ url: 'pages/ReaderPage', params: { id: this.articleId } });
                    })
                  Button('返回文章列表')
                    .layoutWeight(1)
                    .height(42)
                    .backgroundColor('#F7E7D2')
                    .fontColor(C_AMBER)
                    .onClick(() => {
                      router.back();
                    })
                }
                .width('100%')
                .margin({ top: 8 })
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
          }
          Text('')
            .height(12)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
