import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DictStore } from '../core/dict/DictStore';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { RootEntry, WordEntry } from '../core/model/Types';

interface CetDetailParams {
  wordId: number;
  /** 按当前考试词表顺序左右滑动切换 */
  source?: string;
}

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

/**
 * 四六级词库浏览页：按 四级 / 六级 切换，词频从高到低，上滑增量加载。
 */
@Entry
@Component
struct CetListPage {
  @State exam: string = 'cet4';
  @State words: WordEntry[] = [];
  @State shown: number = 40;
  @State count4: number = 0;
  @State count6: number = 0;
  @State loaded: boolean = false;
  private ctx: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    const dict: DictStore = DictStore.get();
    if (!dict.isLoaded()) {
      dict.load(this.ctx);
    }
    this.count4 = dict.cetCount('cet4');
    this.count6 = dict.cetCount('cet6');
    this.switchExam('cet4');
    this.loaded = true;
  }

  private switchExam(exam: string): void {
    this.exam = exam;
    this.words = DictStore.get().cetList(exam);
    this.shown = 40;
  }

  private async addWord(w: WordEntry): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const added: boolean = await VocabStore.addWord(this.ctx, w.id,
        this.exam === 'cet4' ? 'cet4' : 'cet6', '');
      if (added) {
        SyncStore.syncSoon(this.ctx);
      }
      promptAction.showToast({ message: added ? `已加入生词本：${w.spelling}` : '这个词已经在生词本里了' });
    } catch (e) {
      promptAction.showToast({ message: `加入失败：${(e as Error).message}` });
    }
  }

  private loadMore(): void {
    if (this.shown < this.words.length) {
      this.shown += 40;
    }
  }

  private rootLabel(w: WordEntry): string {
    if (w.rootId <= 0) {
      return '';
    }
    const r: RootEntry | null = DictStore.get().getRoot(w.rootId);
    if (r === null) {
      return '';
    }
    return `词根 ${r.rootText} · ${r.meaningZh}`;
  }

  private openDetail(w: WordEntry): void {
    const params: CetDetailParams = { wordId: w.id, source: this.exam };
    router.pushUrl({ url: 'pages/WordDetailPage', params: params });
  }

  @Builder
  ExamChip(exam: string, label: string) {
    Text(label)
      .fontSize(14)
      .fontWeight(this.exam === exam ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.exam === exam ? Color.White : C_SUB)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .backgroundColor(this.exam === exam ? C_PRIMARY : C_CARD)
      .borderRadius(18)
      .border({ width: 1, color: this.exam === exam ? C_PRIMARY : C_LINE })
      .onClick(() => {
        this.switchExam(exam);
      })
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
        Text('四六级词库')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(`共 ${this.words.length} 词`)
          .fontSize(12)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })

      Row({ space: 10 }) {
        this.ExamChip('cet4', `四级 ${this.count4}`)
        this.ExamChip('cet6', `六级 ${this.count6}`)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      if (this.loaded && this.words.length === 0) {
        Column({ space: 8 }) {
          Text('未找到四六级词库')
            .fontSize(16)
            .fontColor(C_INK)
          Text('请在电脑端运行 tools/build_cet_dict.py 生成 cet.json 后重新打包')
            .fontSize(13)
            .fontColor(C_SUB)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(24)
      } else {
        List({ space: 8 }) {
          ForEach(this.words.slice(0, this.shown), (w: WordEntry) => {
            ListItem() {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(w.spelling)
                      .fontSize(17)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(C_INK)
                    if (w.examTag === 'cet4,cet6') {
                      Text('四六级')
                        .fontSize(10)
                        .fontColor(C_PRIMARY)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor('#E7F1ED')
                        .borderRadius(6)
                    }
                  }

                  Text(w.phoneticUk)
                    .fontSize(11)
                    .fontColor(C_SUB)
                  Text(w.meaningZh)
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (w.example.length > 0) {
                    Text(w.example)
                      .fontSize(12)
                      .fontColor(C_INK)
                      .opacity(0.72)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  if (this.rootLabel(w).length > 0) {
                    Text(this.rootLabel(w))
                      .fontSize(11)
                      .fontColor(C_PRIMARY)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .onClick(() => {
                  this.openDetail(w);
                })

                Text('🔊')
                  .fontSize(20)
                  .padding(6)
                  .onClick(() => {
                    Pronouncer.speak(w.spelling, 'en-US');
                  })
                Button('＋')
                  .width(34)
                  .height(34)
                  .fontSize(16)
                  .backgroundColor('#E7F1ED')
                  .fontColor(C_PRIMARY)
                  .onClick(() => {
                    this.addWord(w);
                  })
              }
              .width('100%')
              .padding(12)
              .backgroundColor(C_CARD)
              .borderRadius(12)
              .border({ width: 1, color: C_LINE })
            }
          }, (w: WordEntry) => `${w.id}`)

          if (this.shown < this.words.length) {
            ListItem() {
              Text('上滑加载更多')
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(12)
                .onClick(() => {
                  this.loadMore();
                })
            }
          }
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 16, right: 16 })
        .scrollBar(BarState.Off)
        .onReachEnd(() => {
          this.loadMore();
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
