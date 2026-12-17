import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { VocabStore } from '../core/db/VocabStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { SyncStore } from '../core/sync/SyncStore';
import { VocabView } from '../core/model/Types';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

@Entry
@Component
struct ReviewPage {
  @State queue: VocabView[] = [];
  @State index: number = 0;
  @State showMeaning: boolean = false;
  @State loaded: boolean = false;
  @State finished: boolean = false;
  @State reviewed: number = 0;
  @State remembered: number = 0;
  @State lastTip: string = '';
  private ctx: common.UIAbilityContext | null = null;
  private studyStart: number = 0;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.studyStart = Date.now();
    this.loadQueue();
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

  private async loadQueue(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const due: VocabView[] = await VocabStore.listDue(this.ctx);
      this.queue = due;
      this.index = 0;
      this.loaded = true;
      this.finished = due.length === 0;
    } catch (e) {
      this.loaded = true;
      this.finished = true;
      console.error(`loadQueue failed: ${JSON.stringify(e)}`);
    }
  }

  private current(): VocabView | null {
    if (this.index >= 0 && this.index < this.queue.length) {
      return this.queue[this.index];
    }
    return null;
  }

  private async submit(grade: number): Promise<void> {
    const item: VocabView | null = this.current();
    if (this.ctx === null || item === null) {
      return;
    }
    try {
      const result = await VocabStore.grade(this.ctx, item.row.id, grade);
      SyncStore.syncSoon(this.ctx);
      this.reviewed += 1;
      if (grade >= 4) {
        this.remembered += 1;
      }
      this.lastTip = result.intervalDays <= 0
        ? '没关系，稍后再复习一次'
        : `下次复习：${result.intervalDays} 天后`;
      if (this.index + 1 >= this.queue.length) {
        this.finished = true;
      } else {
        this.index += 1;
        this.showMeaning = false;
      }
    } catch (e) {
      promptAction.showToast({ message: `保存失败：${JSON.stringify(e)}` });
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('闪卡复习')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(`本次 ${this.reviewed}/${this.queue.length}`)
          .fontSize(12)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })

      if (this.loaded && this.finished) {
        Column({ space: 12 }) {
          Text(this.queue.length === 0 ? '今天没有到期的单词' : '本轮复习完成')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          if (this.reviewed > 0) {
            Text(`复习 ${this.reviewed} 个 · 认识及以上 ${this.remembered} 个`)
              .fontSize(14)
              .fontColor(C_SUB)
            Text(`正确率 ${Math.round(this.remembered * 100 / this.reviewed)}%`)
              .fontSize(16)
              .fontColor(C_PRIMARY)
          } else {
            Text('去今日页添加每日一词，或阅读时收几个生词')
              .fontSize(14)
              .fontColor(C_SUB)
          }
          Button('返回今日')
            .width('70%')
            .height(44)
            .backgroundColor(C_PRIMARY)
            .fontColor(Color.White)
            .onClick(() => {
              router.back();
            })
        }
        .width('100%')
        .padding(28)
        .margin({ top: 40 })
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })
      } else if (this.current() !== null) {
        Column({ space: 14 }) {
          Text(`第 ${this.index + 1} / ${this.queue.length} 张`)
            .fontSize(12)
            .fontColor(C_SUB)

          if (this.current()!.word !== null) {
            Text(this.current()!.word!.spelling)
              .fontSize(36)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
            Text(`${this.current()!.word!.phoneticUk}  [${this.current()!.word!.pos}]`)
              .fontSize(14)
              .fontColor(C_SUB)
            Text('🔊 点击听发音')
              .fontSize(14)
              .fontColor(C_AMBER)
              .onClick(() => {
                Pronouncer.speak(this.current()!.word!.spelling, 'en-GB');
              })
          } else {
            Text(`#${this.current()!.row.wordId}`)
              .fontSize(32)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
            Text('本地词库未收录该词')
              .fontSize(14)
              .fontColor(C_SUB)
          }

          if (this.current()!.row.contextSentence.length > 0) {
            Text(`“${this.current()!.row.contextSentence}”`)
              .fontSize(13)
              .fontColor(C_SUB)
              .textAlign(TextAlign.Center)
              .maxLines(3)
          }

          if (this.showMeaning) {
            if (this.current()!.word !== null) {
              Text(this.current()!.word!.meaningZh)
                .fontSize(20)
                .fontColor(C_INK)
                .textAlign(TextAlign.Center)
              if (this.current()!.word!.example.length > 0) {
                Text(this.current()!.word!.example)
                  .fontSize(14)
                  .fontColor(C_SUB)
                  .textAlign(TextAlign.Center)
                Text(this.current()!.word!.exampleZh)
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .textAlign(TextAlign.Center)
              }
            }
            Text(this.lastTip)
              .fontSize(12)
              .fontColor(C_AMBER)
          }
        }
        .width('100%')
        .padding(24)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        if (!this.showMeaning) {
          Button('显示释义')
            .width('100%')
            .height(48)
            .backgroundColor(C_PRIMARY)
            .fontColor(Color.White)
            .fontSize(16)
            .onClick(() => {
              this.showMeaning = true;
            })
        } else {
          Row({ space: 8 }) {
            Button('忘记')
              .layoutWeight(1)
              .height(46)
              .fontSize(14)
              .backgroundColor('#F6DEDB')
              .fontColor('#9B3B2E')
              .onClick(() => {
                this.submit(0);
              })
            Button('模糊')
              .layoutWeight(1)
              .height(46)
              .fontSize(14)
              .backgroundColor('#F7E7D2')
              .fontColor(C_AMBER)
              .onClick(() => {
                this.submit(2);
              })
            Button('认识')
              .layoutWeight(1)
              .height(46)
              .fontSize(14)
              .backgroundColor('#DFEDE7')
              .fontColor(C_PRIMARY)
              .onClick(() => {
                this.submit(4);
              })
            Button('熟练')
              .layoutWeight(1)
              .height(46)
              .fontSize(14)
              .backgroundColor(C_PRIMARY)
              .fontColor(Color.White)
              .onClick(() => {
                this.submit(5);
              })
          }
          .width('100%')
        }
      } else if (this.loaded) {
        Text('加载中...')
          .fontSize(14)
          .fontColor(C_SUB)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .padding({ left: 16, right: 16 })
  }
}
