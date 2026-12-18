import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  ApiClient,
  PracticeEvaluateRequest,
  PracticeEvaluateResult,
  PracticeIssue
} from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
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
const C_INPUT: string = '#F7F4EC';
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';

interface PracticeParams {
  word?: string;
  wordId?: number;
  gloss?: string;
  sceneKey?: string;
}

/**
 * AI 造句批改（一期）：
 * 用户用目标词写一个英文句子，服务端调用 AI 返回结构化评分、问题清单与更地道版本；
 * 每次成功批改计入日报 practice_count，达标（score >= 3）同时计入 practice_correct_count 并同步云端。
 */
@Entry
@Component
struct PracticePage {
  @State loggedIn: boolean = false;
  @State word: string = '';
  @State gloss: string = '';
  @State sceneKey: string = '';
  @State sentence: string = '';
  @State submitting: boolean = false;
  @State error: string = '';
  @State result: PracticeEvaluateResult | null = null;
  @State resultWord: string = '';
  @State lastSentence: string = '';

  private ctx: common.UIAbilityContext | null = null;
  private studyStart: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.loggedIn = ApiClient.isLoggedIn();
    const params: PracticeParams | undefined = router.getParams() as PracticeParams | undefined;
    if (params !== undefined && params !== null) {
      if (params.word !== undefined && params.word !== null) {
        this.word = params.word;
      }
      if (params.gloss !== undefined && params.gloss !== null) {
        this.gloss = params.gloss;
      }
      if (params.sceneKey !== undefined && params.sceneKey !== null) {
        this.sceneKey = params.sceneKey;
      }
    }
  }

  onPageShow(): void {
    this.studyStart = Date.now();
    this.loggedIn = ApiClient.isLoggedIn();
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

  private async submit(): Promise<void> {
    if (this.submitting) {
      return;
    }
    const word: string = this.word.trim();
    const sentence: string = this.sentence.trim();
    if (word.length === 0) {
      promptAction.showToast({ message: '请先填写目标词' });
      return;
    }
    if (sentence.length < 2) {
      promptAction.showToast({ message: '请先写一个完整的英文句子' });
      return;
    }
    if (sentence.length > 500) {
      promptAction.showToast({ message: '句子不能超过 500 个字符' });
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      promptAction.showToast({ message: '请先登录后再使用 AI 批改' });
      return;
    }
    this.submitting = true;
    this.error = '';
    this.result = null;
    try {
      const req: PracticeEvaluateRequest = {
        word: word,
        gloss: this.gloss.trim(),
        sceneKey: this.sceneKey,
        sentence: sentence
      };
      const res: PracticeEvaluateResult = await ApiClient.evaluatePractice(req);
      this.result = res;
      this.resultWord = word;
      this.lastSentence = sentence;
      if (this.ctx !== null) {
        await VocabStore.bumpDailyCounter(this.ctx, 'practice_count', 1);
        if (res.passed) {
          await VocabStore.bumpDailyCounter(this.ctx, 'practice_correct_count', 1);
        }
        SyncStore.syncSoon(this.ctx);
      }
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message !== undefined && err.message.length > 0
        ? err.message : 'AI 批改失败，请稍后重试';
    } finally {
      this.submitting = false;
    }
  }

  private writeAgain(): void {
    this.result = null;
    this.error = '';
  }

  private useBetterVersion(): void {
    if (this.result === null) {
      return;
    }
    this.sentence = this.result.betterVersion;
    this.result = null;
    this.error = '';
    promptAction.showToast({ message: '已填入更地道的版本，可以继续修改再批改' });
  }

  private resetAll(): void {
    this.word = '';
    this.gloss = '';
    this.sceneKey = '';
    this.sentence = '';
    this.result = null;
    this.error = '';
  }

  private issueTypeLabel(type: string): string {
    if (type === 'grammar') {
      return '语法';
    }
    if (type === 'collocation') {
      return '搭配';
    }
    if (type === 'word_choice') {
      return '用词';
    }
    if (type === 'spelling') {
      return '拼写';
    }
    if (type === 'register') {
      return '语体';
    }
    if (type === 'completeness') {
      return '完整度';
    }
    return '其他';
  }

  private scoreLabel(score: number): string {
    if (score >= 5) {
      return '非常地道';
    }
    if (score >= 4) {
      return '表达不错';
    }
    if (score >= 3) {
      return '基本达意';
    }
    return '需要修改';
  }

  private scoreColor(score: number): string {
    return score >= 3 ? C_PRIMARY : C_DANGER;
  }

  @Builder
  IssueRow(issue: PracticeIssue) {
    Column({ space: 3 }) {
      Row({ space: 6 }) {
        Text(this.issueTypeLabel(issue.type))
          .fontSize(10)
          .fontColor(C_DANGER)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor('#F6DEDB')
          .borderRadius(6)
        if (issue.span.length > 0) {
          Text(issue.span)
            .fontSize(13)
            .fontColor(C_DANGER)
            .fontWeight(FontWeight.Medium)
        }
        if (issue.suggestion.length > 0) {
          Text('→')
            .fontSize(12)
            .fontColor(C_SUB)
          Text(issue.suggestion)
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .fontWeight(FontWeight.Medium)
        }
      }
      .width('100%')

      if (issue.note.length > 0) {
        Text(issue.note)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(C_SUB)
          .width('100%')
      }
    }
    .width('100%')
    .padding(10)
    .backgroundColor(C_INPUT)
    .borderRadius(10)
  }

  @Builder
  ResultCard() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Text(`${this.result!.score}`)
          .fontSize(36)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.scoreColor(this.result!.score))
        Column({ space: 2 }) {
          Text(`/ 5 · ${this.scoreLabel(this.result!.score)}`)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scoreColor(this.result!.score))
          Text(this.result!.passed ? '本次练习已达标，计入日报' : '本次练习未达标，改一改再试')
            .fontSize(11)
            .fontColor(C_SUB)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.result!.passed) {
          Text('达标')
            .fontSize(11)
            .fontColor(C_PRIMARY)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(8)
        }
      }
      .width('100%')

      Text(`目标词：${this.resultWord}`)
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')

      if (!this.result!.usedWord) {
        Text('提示：目标词没有用对或用得不自然，对照下面的批改建议再写一遍。')
          .fontSize(12)
          .lineHeight(18)
          .fontColor(C_DANGER)
          .width('100%')
          .padding(10)
          .backgroundColor('#F6DEDB')
          .borderRadius(10)
      }

      Column({ space: 4 }) {
        Text('AI 点评')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .width('100%')
        Text(this.result!.comment)
          .fontSize(14)
          .lineHeight(21)
          .fontColor(C_INK)
          .width('100%')
      }
      .width('100%')
      .padding(12)
      .backgroundColor(C_PRIMARY_SOFT)
      .borderRadius(12)

      if (this.result!.betterVersion.length > 0) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text('更地道的版本')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_AMBER)
            Blank()
            Text('🔊 听一听')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .onClick(() => {
                Pronouncer.speak(this.result!.betterVersion, 'en-US');
              })
          }
          .width('100%')

          Text(this.result!.betterVersion)
            .fontSize(15)
            .lineHeight(22)
            .fontColor(C_INK)
            .width('100%')

          if (this.result!.betterVersion !== this.lastSentence) {
            Text('采用这个版本再改')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ top: 2, bottom: 2 })
              .onClick(() => {
                this.useBetterVersion();
              })
          } else {
            Text('这句已经和你的原句一致，说明表达已经不错。')
              .fontSize(11)
              .fontColor(C_SUB)
              .width('100%')
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor('#FBF4E8')
        .borderRadius(12)
        .border({ width: 1, color: C_LINE })
      }

      Column({ space: 6 }) {
        Text(this.result!.issues.length === 0 ? '问题清单' : `问题清单（${this.result!.issues.length} 项）`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .width('100%')
        if (this.result!.issues.length === 0) {
          Text('没有发现明显语法或搭配问题，继续保持。')
            .fontSize(12)
            .fontColor(C_SUB)
            .width('100%')
        } else {
          ForEach(this.result!.issues, (issue: PracticeIssue, idx: number) => {
            this.IssueRow(issue)
          }, (issue: PracticeIssue, idx: number) => `${idx}-${issue.span}-${issue.suggestion}`)
        }
      }
      .width('100%')

      Row({ space: 10 }) {
        Button('再写一遍')
          .fontSize(14)
          .height(42)
          .layoutWeight(1)
          .backgroundColor(C_PRIMARY)
          .fontColor(Color.White)
          .onClick(() => {
            this.writeAgain();
          })
        Button('换个词')
          .fontSize(14)
          .height(42)
          .layoutWeight(1)
          .backgroundColor(C_PRIMARY_SOFT)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            this.resetAll();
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

  build() {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('AI 造句批改')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text('技巧库 ›')
          .fontSize(12)
          .fontColor(C_PRIMARY)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            router.pushUrl({ url: 'pages/TipsPage' });
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 6 })

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 6 }) {
            Text('用目标词写一个英文句子')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
              .width('100%')
            Text('AI 会检查目标词是否用对，以及语法、搭配、用词和语体，并给出一个更地道的版本。每次批改约需几秒钟。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor(C_SUB)
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          if (!this.loggedIn) {
            Column({ space: 8 }) {
              Text('请先登录后再使用 AI 批改')
                .fontSize(13)
                .fontColor(C_DANGER)
                .width('100%')
              Button('去登录')
                .height(38)
                .fontSize(13)
                .backgroundColor(C_PRIMARY)
                .fontColor(Color.White)
                .onClick(() => {
                  router.pushUrl({ url: 'pages/LoginPage' });
                })
            }
            .width('100%')
            .padding(12)
            .backgroundColor('#F6DEDB')
            .borderRadius(12)
          }

          Column({ space: 10 }) {
            Text('目标词')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_SUB)
              .width('100%')
            TextInput({ placeholder: '例如 discuss', text: this.word })
              .height(44)
              .width('100%')
              .maxLength(64)
              .fontSize(16)
              .fontColor(C_INK)
              .placeholderColor(C_HINT)
              .backgroundColor(C_INPUT)
              .borderRadius(12)
              .padding({ left: 12, right: 12 })
              .onChange((value: string) => {
                this.word = value;
              })

            if (this.gloss.length > 0) {
              Text(`释义：${this.gloss}`)
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
            } else {
              TextInput({ placeholder: '中文释义（可选，帮助 AI 判断词义）', text: this.gloss })
                .height(40)
                .width('100%')
                .maxLength(120)
                .fontSize(13)
                .fontColor(C_INK)
                .placeholderColor(C_HINT)
                .backgroundColor(C_INPUT)
                .borderRadius(12)
                .padding({ left: 12, right: 12 })
                .onChange((value: string) => {
                  this.gloss = value;
                })
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          Column({ space: 8 }) {
            Row() {
              Text('你的英文句子')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_SUB)
              Blank()
              Text(`${this.sentence.length}/500`)
                .fontSize(11)
                .fontColor(C_SUB)
            }
            .width('100%')

            TextArea({
              text: this.sentence,
              placeholder: 'Write one English sentence using the target word...'
            })
              .height(110)
              .width('100%')
              .maxLength(500)
              .fontSize(15)
              .fontColor(C_INK)
              .placeholderColor(C_HINT)
              .backgroundColor(C_INPUT)
              .borderRadius(12)
              .padding(12)
              .onChange((value: string) => {
                this.sentence = value;
              })

            Text('小提示：提交前先检查主谓一致、时态和固定搭配；不确定的表达先写完再让 AI 批改。')
              .fontSize(11)
              .lineHeight(17)
              .fontColor(C_SUB)
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })

          Button(this.submitting ? 'AI 正在批改…' : 'AI 批改')
            .width('100%')
            .height(46)
            .fontSize(15)
            .backgroundColor(this.submitting ? '#C9D3CF' : C_PRIMARY)
            .fontColor(Color.White)
            .enabled(!this.submitting && this.loggedIn)
            .onClick(() => {
              this.submit();
            })

          if (this.error.length > 0) {
            Column({ space: 6 }) {
              Text(this.error)
                .fontSize(12)
                .lineHeight(18)
                .fontColor(C_DANGER)
                .width('100%')
              Text('可以直接再点一次「AI 批改」重试，原句会保留。')
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor('#F6DEDB')
            .borderRadius(12)
          }

          if (this.result !== null) {
            this.ResultCard()
          }

          Text('AI 批改结果仅供参考，重点看批改理由并自己再写一遍；达标线为 3 分。')
            .fontSize(11)
            .lineHeight(17)
            .fontColor(C_SUB)
            .width('100%')
          Text('')
            .height(12)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
