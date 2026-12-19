import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ApiClient, AiArticleRequest } from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';
import {
  ARTICLE_SCENES,
  ArticleElements,
  ArticleSceneDef,
  MAX_KEYWORDS,
  MAX_PROMPT_LEN,
  MAX_TOPIC_LEN,
  articleSceneByKey,
  buildEnhancedPrompt
} from '../core/article/ArticleScenes';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_SOFT: string = '#EAF3EE';
const C_WARN_BG: string = '#FBF0DC';
const C_DANGER_BG: string = '#F6DEDB';
const C_DANGER: string = '#9B3B2E';

const LEVELS: string[] = ['A2', 'B1', 'B2', 'C1'];

@Entry
@Component
struct AiArticlePage {
  @State sceneKey: string = 'daily';
  @State selectedKeywords: string[] = [];
  @State topic: string = 'A morning in my city';
  @State elements: ArticleElements = { time: '', place: '', people: '', event: '' };
  @State promptOpen: boolean = false;
  @State enhancedPrompt: string = '';
  @State promptManualEdited: boolean = false;
  @State levelIndex: number = 1;
  @State wordCount: number = 250;
  @State content: string = '';
  @State generating: boolean = false;
  @State meta: string = '';
  @State errorMsg: string = '';
  @State articleId: number = 0;
  private generatedPrompt: string = '';
  private enhancedSig: string = '';
  private ctx: common.UIAbilityContext | null = null;
  private studyStart: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.studyStart = Date.now();
    this.enhancedSig = this.conditionsSignature();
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

  private currentScene(): ArticleSceneDef {
    return articleSceneByKey(this.sceneKey);
  }

  private conditionsSignature(): string {
    const e: ArticleElements = this.elements;
    return [this.sceneKey, this.selectedKeywords.join(','), this.topic.trim(),
      e.time.trim(), e.place.trim(), e.people.trim(), e.event.trim(),
      LEVELS[this.levelIndex], `${this.wordCount}`].join('|');
  }

  private isPromptStale(): boolean {
    return this.promptOpen && this.enhancedPrompt.trim().length > 0
      && this.enhancedSig !== this.conditionsSignature();
  }

  private selectScene(key: string): void {
    if (this.generating || this.sceneKey === key) {
      return;
    }
    this.sceneKey = key;
    this.selectedKeywords = [];
  }

  private toggleKeyword(kw: string): void {
    if (this.generating) {
      return;
    }
    const idx: number = this.selectedKeywords.indexOf(kw);
    if (idx >= 0) {
      this.selectedKeywords = this.selectedKeywords.filter((k: string) => k !== kw);
      return;
    }
    if (this.selectedKeywords.length >= MAX_KEYWORDS) {
      promptAction.showToast({ message: `最多选择 ${MAX_KEYWORDS} 个关键词` });
      return;
    }
    this.selectedKeywords = this.selectedKeywords.concat([kw]);
  }

  private clearKeywords(): void {
    if (this.generating) {
      return;
    }
    this.selectedKeywords = [];
  }

  private applySampleTopic(sample: string): void {
    if (this.generating) {
      return;
    }
    this.topic = sample;
  }

  private updateElement(field: string, value: string): void {
    if (this.generating) {
      return;
    }
    const cur: ArticleElements = this.elements;
    if (field === 'time') {
      this.elements = { time: value, place: cur.place, people: cur.people, event: cur.event };
    } else if (field === 'place') {
      this.elements = { time: cur.time, place: value, people: cur.people, event: cur.event };
    } else if (field === 'people') {
      this.elements = { time: cur.time, place: cur.place, people: value, event: cur.event };
    } else if (field === 'event') {
      this.elements = { time: cur.time, place: cur.place, people: cur.people, event: value };
    }
  }

  private enhancePrompt(): void {
    if (this.generating) {
      return;
    }
    if (this.promptManualEdited && this.enhancedPrompt !== this.generatedPrompt) {
      AlertDialog.show({
        title: '覆盖已手动编辑的提示词？',
        message: '重新增强会用新生成的提示词替换你当前修改的内容。',
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '覆盖',
          action: () => {
            this.applyEnhancedPrompt();
          }
        }
      });
      return;
    }
    this.applyEnhancedPrompt();
  }

  private applyEnhancedPrompt(): void {
    const sc: ArticleSceneDef = this.currentScene();
    const text: string = buildEnhancedPrompt(sc, this.selectedKeywords, this.topic, this.elements,
      LEVELS[this.levelIndex], this.wordCount);
    const clipped: string = text.length > MAX_PROMPT_LEN ? text.substring(0, MAX_PROMPT_LEN) : text;
    this.enhancedPrompt = clipped;
    this.generatedPrompt = clipped;
    this.promptOpen = true;
    this.promptManualEdited = false;
    this.enhancedSig = this.conditionsSignature();
  }

  private clearPrompt(): void {
    if (this.generating) {
      return;
    }
    this.enhancedPrompt = '';
    this.generatedPrompt = '';
    this.promptOpen = false;
    this.promptManualEdited = false;
    this.enhancedSig = this.conditionsSignature();
  }

  private async generate(): Promise<void> {
    if (this.generating) {
      return;
    }
    const topicClean: string = this.topic.trim();
    if (topicClean.length > MAX_TOPIC_LEN) {
      promptAction.showToast({ message: `主题最多 ${MAX_TOPIC_LEN} 字` });
      return;
    }
    if (this.enhancedPrompt.trim().length > MAX_PROMPT_LEN) {
      promptAction.showToast({ message: `增强提示词最多 ${MAX_PROMPT_LEN} 字` });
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
      articleScene: this.sceneKey,
      topic: topicClean,
      keywords: this.selectedKeywords,
      elements: {
        time: this.elements.time.trim(),
        place: this.elements.place.trim(),
        people: this.elements.people.trim(),
        event: this.elements.event.trim()
      },
      enhancedPrompt: this.enhancedPrompt.trim(),
      prompt: '',
      cefrLevel: LEVELS[this.levelIndex],
      wordCount: this.wordCount,
      words: []
    };
    await ApiClient.streamAi(req, (text: string) => {
      this.content += text;
      this.meta = `生成中... 已收到 ${this.content.length} 字符`;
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

  @Builder
  SceneSection() {
    Column({ space: 10 }) {
      Row() {
        Text('选择场景')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_INK)
        Blank()
        Text(this.currentScene().label)
          .fontSize(12)
          .fontColor(Color.White)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(C_PRIMARY)
          .borderRadius(8)
      }
      .width('100%')

      Scroll() {
        Row({ space: 8 }) {
          ForEach(ARTICLE_SCENES, (sc: ArticleSceneDef) => {
            Column({ space: 4 }) {
              Text(sc.label)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.sceneKey === sc.key ? Color.White : C_INK)
              Text(sc.goal)
                .fontSize(10)
                .lineHeight(14)
                .fontColor(this.sceneKey === sc.key ? '#E6F1ED' : C_SUB)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .width(140)
            .height(72)
            .padding(10)
            .backgroundColor(this.sceneKey === sc.key ? C_PRIMARY : C_BG)
            .borderRadius(12)
            .border({ width: 1, color: this.sceneKey === sc.key ? C_PRIMARY : C_LINE })
            .onClick(() => {
              this.selectScene(sc.key);
            })
          }, (sc: ArticleSceneDef) => sc.key)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      Text(`写作目标：${this.currentScene().goal}`)
        .fontSize(12)
        .lineHeight(18)
        .fontColor(C_SUB)
        .width('100%')

      Text('示例主题（点击填入主题框）')
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.currentScene().sampleTopics, (sample: string) => {
          Text(sample)
            .fontSize(12)
            .fontColor(C_PRIMARY)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(C_SOFT)
            .borderRadius(14)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.applySampleTopic(sample);
            })
        }, (sample: string) => `${this.sceneKey}-${sample}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .enabled(!this.generating)
  }

  @Builder
  KeywordSection() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('关键词线索')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_INK)
        Text(`已选 ${this.selectedKeywords.length} / ${MAX_KEYWORDS}`)
          .fontSize(11)
          .fontColor(this.selectedKeywords.length > 0 ? C_PRIMARY : C_SUB)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(this.selectedKeywords.length > 0 ? C_SOFT : '#F1EDE4')
          .borderRadius(6)
        Blank()
        Text('清空')
          .fontSize(12)
          .fontColor(this.selectedKeywords.length > 0 ? C_AMBER : '#B9B2A6')
          .padding({ left: 4, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            this.clearKeywords();
          })
      }
      .width('100%')

      Text('选择与写作内容相关的关键词，将作为生成条件辅助展开细节（可多选，最多 8 个）。')
        .fontSize(11)
        .lineHeight(17)
        .fontColor(C_SUB)
        .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.currentScene().keywords, (kw: string) => {
          Text(kw)
            .fontSize(12)
            .fontColor(this.selectedKeywords.indexOf(kw) >= 0 ? Color.White : C_INK)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(this.selectedKeywords.indexOf(kw) >= 0 ? C_PRIMARY : C_BG)
            .borderRadius(14)
            .border({ width: 1, color: this.selectedKeywords.indexOf(kw) >= 0 ? C_PRIMARY : C_LINE })
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.toggleKeyword(kw);
            })
        }, (kw: string) => `${this.sceneKey}:${kw}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .enabled(!this.generating)
  }

  @Builder
  ElementField(label: string, placeholder: string, field: string, value: string, maxLen: number) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')
      TextInput({ placeholder: placeholder, text: value })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor('#A8A296')
        .backgroundColor(C_BG)
        .borderRadius(10)
        .maxLength(maxLen)
        .onChange((v: string) => {
          this.updateElement(field, v);
        })
    }
    .width('48%')
    .margin({ bottom: 10 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  TopicSection() {
    Column({ space: 10 }) {
      Row() {
        Text('主题与要素')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_INK)
        Blank()
        Text(`${this.topic.length} / ${MAX_TOPIC_LEN}`)
          .fontSize(11)
          .fontColor(C_SUB)
      }
      .width('100%')

      Text('主题（选填，支持多行输入；留空时按场景、关键词和要素自动构思）')
        .fontSize(12)
        .lineHeight(17)
        .fontColor(C_SUB)
        .width('100%')
      TextArea({ placeholder: '例如：My experience of preparing a speech\n可换行补充具体内容', text: this.topic })
        .height(96)
        .fontSize(14)
        .fontColor(C_INK)
        .placeholderColor('#A8A296')
        .backgroundColor(C_BG)
        .borderRadius(10)
        .padding(10)
        .maxLength(MAX_TOPIC_LEN)
        .onChange((v: string) => {
          if (!this.generating) {
            this.topic = v;
          }
        })

      Text('补充要素（选填，中英文均可）')
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')
        .margin({ top: 2 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        this.ElementField('时间', '如：上周五晚上', 'time', this.elements.time, 60)
        this.ElementField('地点', '如：学校图书馆', 'place', this.elements.place, 60)
        this.ElementField('人物', '如：我和室友', 'people', this.elements.people, 60)
        this.ElementField('事件', '一句话写清发生了什么', 'event', this.elements.event, 120)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .enabled(!this.generating)
  }

  @Builder
  PromptSection() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('增强提示词（可选）')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_INK)
        Blank()
        if (this.promptManualEdited) {
          Text('已手动编辑')
            .fontSize(10)
            .fontColor(C_AMBER)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor(C_WARN_BG)
            .borderRadius(6)
        }
      }
      .width('100%')

      Text('结合场景、关键词、主题和要素生成本地提示词草稿，可继续手动修改；不增强也能直接生成。')
        .fontSize(11)
        .lineHeight(17)
        .fontColor(C_SUB)
        .width('100%')

      Row({ space: 10 }) {
        Button(this.promptOpen ? '重新增强' : '增强提示词')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .backgroundColor(C_PRIMARY)
          .fontColor(Color.White)
          .enabled(!this.generating)
          .onClick(() => {
            this.enhancePrompt();
          })
        if (this.promptOpen) {
          Button('清空')
            .width(84)
            .height(38)
            .fontSize(13)
            .backgroundColor('#F1EBE0')
            .fontColor(C_INK)
            .enabled(!this.generating)
            .onClick(() => {
              this.clearPrompt();
            })
        }
      }
      .width('100%')

      if (this.isPromptStale()) {
        Text('条件已变化，建议重新增强提示词')
          .fontSize(11)
          .fontColor(C_AMBER)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .backgroundColor(C_WARN_BG)
          .borderRadius(8)
          .width('100%')
      }

      if (this.promptOpen) {
        TextArea({ placeholder: '增强提示词草稿（可编辑）', text: this.enhancedPrompt })
          .height(170)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(C_INK)
          .placeholderColor('#A8A296')
          .backgroundColor(C_BG)
          .borderRadius(10)
          .padding(10)
          .maxLength(MAX_PROMPT_LEN)
          .onChange((v: string) => {
            if (this.generating) {
              return;
            }
            this.enhancedPrompt = v;
            if (v !== this.generatedPrompt) {
              this.promptManualEdited = true;
            }
          })
        Row() {
          Blank()
          Text(`${this.enhancedPrompt.length} / ${MAX_PROMPT_LEN}`)
            .fontSize(11)
            .fontColor(C_SUB)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .enabled(!this.generating)
  }

  @Builder
  SettingsSection() {
    Column({ space: 10 }) {
      Text('生成设置')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_INK)
        .width('100%')
      Text(`CEFR 等级：${LEVELS[this.levelIndex]}`)
        .fontSize(12)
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
              if (!this.generating) {
                this.levelIndex = index;
              }
            })
        }, (level: string) => level)
      }
      .width('100%')

      Text(`目标字数：约 ${this.wordCount} 词`)
        .fontSize(12)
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
        .enabled(!this.generating)
        .onChange((value: number) => {
          if (!this.generating) {
            this.wordCount = Math.round(value);
          }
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
      if (this.generating) {
        Text('生成期间已锁定表单，请稍候...')
          .fontSize(11)
          .fontColor(C_SUB)
          .width('100%')
      }
      Text('生成内容由服务端按额度校验后流式返回，释义与音标仍由本地词库反查，不由模型编造。')
        .fontSize(11)
        .lineHeight(17)
        .fontColor(C_SUB)
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .enabled(!this.generating)
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .padding({ top: 8, bottom: 8 })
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
          this.SceneSection()
          this.KeywordSection()
          this.TopicSection()
          this.PromptSection()
          this.SettingsSection()

          if (this.meta.length > 0) {
            Text(this.meta)
              .fontSize(12)
              .fontColor(C_AMBER)
              .width('100%')
          }
          if (this.errorMsg.length > 0) {
            Text(this.errorMsg)
              .fontSize(13)
              .fontColor(C_DANGER)
              .width('100%')
              .padding(12)
              .backgroundColor(C_DANGER_BG)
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
