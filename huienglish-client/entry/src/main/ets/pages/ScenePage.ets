import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DictStore } from '../core/dict/DictStore';
import { LOCAL_SCENES, LocalScene } from '../core/dict/ScenePresets';
import { ApiClient, SceneCatalogResult, SceneItem, SceneWordsResult } from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { WordEntry } from '../core/model/Types';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

interface SceneWordView {
  word: string;
  gloss: string;
  example: string;
  exampleZh: string;
  phonetic: string;
  wordId: number;
}

interface SceneGroupView {
  title: string;
  hint: string;
  words: SceneWordView[];
}

interface SceneWordDetailParams {
  wordId: number;
  source: string;
}

/**
 * 场景词汇：按真实环境/场景学习英语单词。
 * 登录后由 AI 生成场景清单与每个场景的分组单词（服务端缓存）；未登录/离线/失败使用内置场景词表兜底。
 */
@Entry
@Component
struct ScenePage {
  @State loggedIn: boolean = false;
  @State scenes: SceneItem[] = [];
  @State fromAi: boolean = false;
  @State catalogLoading: boolean = false;
  @State catalogError: string = '';
  @State catalogCached: boolean = false;

  @State selected: SceneItem | null = null;
  @State groups: SceneGroupView[] = [];
  @State sceneLoading: boolean = false;
  @State sceneError: string = '';
  @State sceneCached: boolean = false;
  @State sceneFromAi: boolean = false;
  @State addedWords: string[] = [];

  private ctx: common.UIAbilityContext | null = null;
  private dict: DictStore = DictStore.get();
  private studyStart: number = 0;
  private catalogSeq: number = 0;
  private sceneSeq: number = 0;
  private catalogTried: boolean = false;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    if (!this.dict.isLoaded()) {
      this.dict.load(this.ctx);
    }
    this.loggedIn = ApiClient.isLoggedIn();
    this.scenes = this.localSceneItems();
  }

  onPageShow(): void {
    this.studyStart = Date.now();
    const logged: boolean = ApiClient.isLoggedIn();
    const wasLogged: boolean = this.loggedIn;
    this.loggedIn = logged;
    if (logged && !this.catalogTried && !this.fromAi) {
      this.catalogTried = true;
      this.loadCatalog(false);
    } else if (!logged && wasLogged) {
      // 退出登录后回到内置场景
      this.fromAi = false;
      this.catalogTried = false;
      this.scenes = this.localSceneItems();
      this.selected = null;
      this.groups = [];
      this.sceneSeq += 1;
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

  private localSceneItems(): SceneItem[] {
    const out: SceneItem[] = [];
    for (const s of LOCAL_SCENES) {
      out.push({ key: s.key, nameEn: s.nameEn, nameZh: s.nameZh, icon: s.icon, desc: s.desc });
    }
    return out;
  }

  // ------------------------------------------------------------------ 场景清单（AI + 本地兜底）

  private async loadCatalog(refresh: boolean): Promise<void> {
    if (this.catalogLoading) {
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.loggedIn = false;
      promptAction.showToast({ message: '请先登录后再使用 AI 生成场景清单' });
      return;
    }
    this.loggedIn = true;
    this.catalogSeq += 1;
    const seq: number = this.catalogSeq;
    this.catalogLoading = true;
    this.catalogError = '';
    try {
      const res: SceneCatalogResult = await ApiClient.getSceneCatalog(refresh);
      if (seq !== this.catalogSeq) {
        return;
      }
      if (res.scenes !== undefined && res.scenes !== null && res.scenes.length > 0) {
        this.scenes = res.scenes;
        this.fromAi = true;
        this.catalogCached = res.cached;
        // 已打开某场景时：若新清单仍包含该场景则保留
        if (this.selected !== null) {
          let still: SceneItem | null = null;
          for (const s of res.scenes) {
            if (s.key === this.selected.key) {
              still = s;
              break;
            }
          }
          if (still === null) {
            this.selected = null;
            this.groups = [];
            this.sceneSeq += 1;
          }
        }
      }
    } catch (e) {
      if (seq !== this.catalogSeq) {
        return;
      }
      const err: Error = e as Error;
      this.catalogError = err.message !== undefined && err.message.length > 0
        ? `AI 场景清单生成失败：${err.message}`
        : 'AI 场景清单生成失败，请稍后重试';
    } finally {
      if (seq === this.catalogSeq) {
        this.catalogLoading = false;
      }
    }
  }

  // ------------------------------------------------------------------ 场景分组单词

  private openScene(scene: SceneItem): void {
    this.selected = scene;
    this.groups = [];
    this.sceneError = '';
    this.sceneCached = false;
    this.sceneLoading = false;
    this.addedWords = [];
    this.sceneSeq += 1;
    if (this.fromAi && ApiClient.isLoggedIn()) {
      this.sceneFromAi = true;
      this.loadSceneWords(scene, false);
    } else {
      this.sceneFromAi = false;
      this.loadLocalScene(scene);
    }
  }

  private findLocalScene(key: string, nameZh: string): LocalScene | null {
    for (const s of LOCAL_SCENES) {
      if (s.key === key || s.nameZh === nameZh) {
        return s;
      }
    }
    return null;
  }

  private toWordView(word: string, gloss: string, example: string, exampleZh: string): SceneWordView {
    const hit: WordEntry | null = this.dict.lookup(word);
    let g: string = gloss.length > 0 ? gloss : '';
    if (g.length === 0 && hit !== null) {
      g = hit.meaningZh;
    }
    if (g.length === 0) {
      g = '本地词库暂无释义';
    }
    let ex: string = example;
    let exZh: string = exampleZh;
    if (ex.length === 0 && hit !== null) {
      ex = hit.example;
      exZh = hit.exampleZh;
    }
    return {
      word: word,
      gloss: g,
      example: ex,
      exampleZh: exZh,
      phonetic: hit !== null ? hit.phoneticUk : '',
      wordId: hit !== null ? hit.id : 0
    };
  }

  private loadLocalScene(scene: SceneItem): void {
    const local: LocalScene | null = this.findLocalScene(scene.key, scene.nameZh);
    this.sceneFromAi = false;
    this.sceneLoadedLocal(local);
  }

  private sceneLoadedLocal(local: LocalScene | null): void {
    if (local === null) {
      this.groups = [];
      this.sceneError = '这个场景由 AI 生成，请登录后加载分组词汇';
      return;
    }
    const out: SceneGroupView[] = [];
    for (const g of local.groups) {
      const words: SceneWordView[] = [];
      for (const w of g.words) {
        words.push(this.toWordView(w, '', '', ''));
      }
      out.push({ title: g.title, hint: g.hint, words: words });
    }
    this.groups = out;
  }

  private async loadSceneWords(scene: SceneItem, refresh: boolean): Promise<void> {
    if (this.sceneLoading) {
      return;
    }
    this.sceneSeq += 1;
    const seq: number = this.sceneSeq;
    this.sceneLoading = true;
    this.sceneError = '';
    try {
      const res: SceneWordsResult = await ApiClient.getSceneWords(scene.key, refresh);
      if (seq !== this.sceneSeq || this.selected === null || this.selected.key !== scene.key) {
        return;
      }
      const out: SceneGroupView[] = [];
      for (const g of res.groups) {
        const words: SceneWordView[] = [];
        for (const w of g.words) {
          words.push(this.toWordView(w.word, w.gloss, w.example, w.exampleZh));
        }
        out.push({ title: g.title, hint: g.hint, words: words });
      }
      this.groups = out;
      this.sceneFromAi = true;
      this.sceneCached = res.cached;
    } catch (e) {
      if (seq !== this.sceneSeq || this.selected === null || this.selected.key !== scene.key) {
        return;
      }
      const err: Error = e as Error;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '请稍后重试';
      if (this.groups.length > 0 && this.sceneFromAi) {
        // 刷新失败时保留已展示的 AI 结果，不退回本地词表
        this.sceneError = `AI 生成失败，仍展示上次结果：${msg}`;
      } else {
        const local: LocalScene | null = this.findLocalScene(scene.key, scene.nameZh);
        if (local !== null) {
          this.sceneFromAi = false;
          this.sceneLoadedLocal(local);
          this.sceneError = `AI 生成失败，已展示内置词表：${msg}`;
        } else {
          this.sceneError = `加载场景词汇失败：${msg}`;
        }
      }
    } finally {
      if (seq === this.sceneSeq) {
        this.sceneLoading = false;
      }
    }
  }

  private retryScene(): void {
    if (this.selected === null) {
      return;
    }
    if (this.fromAi && ApiClient.isLoggedIn()) {
      this.sceneFromAi = true;
      this.sceneLoading = false;
      this.loadSceneWords(this.selected, false);
    } else {
      this.loadLocalScene(this.selected);
    }
  }

  private goBack(): void {
    if (this.selected !== null) {
      this.selected = null;
      this.groups = [];
      this.sceneError = '';
      this.sceneLoading = false;
      this.sceneFromAi = false;
      this.sceneSeq += 1;
      return;
    }
    router.back();
  }

  onBackPress(): boolean {
    if (this.selected !== null) {
      this.goBack();
      return true;
    }
    return false;
  }

  private totalWords(): number {
    let n: number = 0;
    for (const g of this.groups) {
      n += g.words.length;
    }
    return n;
  }

  private sceneSourceLabel(): string {
    if (this.sceneFromAi) {
      return this.sceneCached ? 'AI 生成 · 已缓存' : 'AI 生成';
    }
    return '内置词表';
  }

  private openWord(w: SceneWordView): void {
    if (w.wordId <= 0) {
      promptAction.showToast({ message: `本地词库暂未收录：${w.word}` });
      return;
    }
    const params: SceneWordDetailParams = { wordId: w.wordId, source: 'all' };
    router.pushUrl({ url: 'pages/WordDetailPage', params: params });
  }

  private async addSceneWord(w: SceneWordView): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    if (w.wordId <= 0) {
      promptAction.showToast({ message: `本地词库暂未收录：${w.word}` });
      return;
    }
    try {
      const added: boolean = await VocabStore.addWord(this.ctx, w.wordId, 'scene', '');
      if (added) {
        if (!this.addedWords.includes(w.word)) {
          this.addedWords = this.addedWords.concat([w.word]);
        }
        SyncStore.syncSoon(this.ctx);
      }
      promptAction.showToast({ message: added ? `已加入生词本：${w.word}` : '这个词已经在生词本里了' });
    } catch (e) {
      promptAction.showToast({ message: `加入失败：${(e as Error).message}` });
    }
  }

  // ------------------------------------------------------------------ UI

  @Builder
  WordRow(w: SceneWordView) {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(w.word)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
          if (w.phonetic.length > 0) {
            Text(w.phonetic)
              .fontSize(11)
              .fontColor(C_SUB)
              .maxLines(1)
          }
          if (this.addedWords.includes(w.word)) {
            Text('已加入')
              .fontSize(10)
              .fontColor(C_PRIMARY)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(6)
          }
        }

        Text(w.gloss)
          .fontSize(13)
          .fontColor(C_SUB)
          .width('100%')

        if (w.example.length > 0) {
          Text(w.example)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(C_INK)
            .opacity(0.82)
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (w.exampleZh.length > 0) {
          Text(w.exampleZh)
            .fontSize(11)
            .lineHeight(17)
            .fontColor(C_SUB)
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.openWord(w);
      })

      Column({ space: 6 }) {
        Text('🔊')
          .fontSize(19)
          .padding({ left: 4, right: 4, top: 2, bottom: 2 })
          .onClick(() => {
            Pronouncer.speak(w.word, 'en-US');
          })
        Text(this.addedWords.includes(w.word) ? '✓' : '＋')
          .fontSize(15)
          .fontColor(this.addedWords.includes(w.word) ? C_PRIMARY : Color.White)
          .textAlign(TextAlign.Center)
          .width(30)
          .height(30)
          .backgroundColor(this.addedWords.includes(w.word) ? C_PRIMARY_SOFT : C_PRIMARY)
          .borderRadius(15)
          .onClick(() => {
            this.addSceneWord(w);
          })
      }
    }
    .width('100%')
    .padding({ top: 8, bottom: 10 })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  SceneList() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 6 }) {
          Text('按真实场景分组记单词')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .width('100%')
          Text('AI 生成场景清单（机场、餐厅、职场、就医等），每个场景按子情境 / 词性分成 4 组，\n'
            + '每词配中文释义与例句；点单词可查看联想词网和 AI 多条例句。')
            .fontSize(12)
            .lineHeight(19)
            .fontColor(C_SUB)
            .width('100%')
          Row({ space: 6 }) {
            Text(this.fromAi
              ? (this.catalogCached ? '当前：AI 场景清单（已缓存）' : '当前：AI 场景清单')
              : '当前：内置场景词表')
              .fontSize(11)
              .fontColor(this.fromAi ? C_PRIMARY : C_AMBER)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.fromAi ? C_PRIMARY_SOFT : '#F7E7D2')
              .borderRadius(8)
            Blank()
            if (!this.loggedIn) {
              Text('登录后用 AI 生成 ›')
                .fontSize(11)
                .fontColor(C_PRIMARY)
                .onClick(() => {
                  router.pushUrl({ url: 'pages/LoginPage' });
                })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        if (this.catalogLoading) {
          Text('AI 正在生成场景清单…首次约需 10–30 秒，期间可先使用内置场景')
            .fontSize(12)
            .fontColor(C_PRIMARY)
            .width('100%')
            .padding(12)
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
        }

        if (this.catalogError.length > 0) {
          Column({ space: 8 }) {
            Text(this.catalogError)
              .fontSize(12)
              .fontColor('#9B3B2E')
              .width('100%')
            Row({ space: 8 }) {
              Button(this.catalogLoading ? '重试中…' : '重试')
                .height(34)
                .fontSize(12)
                .backgroundColor(C_PRIMARY)
                .fontColor(Color.White)
                .enabled(!this.catalogLoading)
                .onClick(() => {
                  this.loadCatalog(this.fromAi);
                })
              Text('已保留当前场景列表')
                .fontSize(11)
                .fontColor(C_SUB)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#F6DEDB')
          .borderRadius(12)
        }

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.scenes, (scene: SceneItem) => {
            Column({ space: 4 }) {
              Row() {
                Text(scene.icon)
                  .fontSize(26)
                Blank()
                Text(this.fromAi ? 'AI' : '内置')
                  .fontSize(10)
                  .fontColor(this.fromAi ? C_PRIMARY : C_AMBER)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .backgroundColor(this.fromAi ? C_PRIMARY_SOFT : '#F7E7D2')
                  .borderRadius(6)
              }
              .width('100%')

              Text(scene.nameZh)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
                .width('100%')
              Text(scene.nameEn)
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(scene.desc)
                .fontSize(11)
                .lineHeight(16)
                .fontColor(C_SUB)
                .width('100%')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .width('48.5%')
            .height(146)
            .padding(12)
            .margin({ bottom: 10 })
            .backgroundColor(C_CARD)
            .borderRadius(14)
            .border({ width: 1, color: C_LINE })
            .onClick(() => {
              this.openScene(scene);
            })
          }, (scene: SceneItem) => `${scene.key}-${this.fromAi ? 'ai' : 'local'}`)
        }
        .width('100%')

        Text('提示：AI 生成的场景清单与分组词汇会缓存在服务端，重复进入不会重复消耗；'
          + '登录后可点右上角「AI 换一批」重新生成。未登录或离线时可使用内置场景词表学习。')
          .fontSize(11)
          .lineHeight(17)
          .fontColor(C_SUB)
          .width('100%')
        Text('')
          .height(8)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6 })
    }
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
  }

  @Builder
  SceneDetail() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(this.selected!.icon)
              .fontSize(26)
            Column({ space: 2 }) {
              Text(this.selected!.nameZh)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              Text(this.selected!.nameEn)
                .fontSize(12)
                .fontColor(C_SUB)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.sceneSourceLabel())
              .fontSize(10)
              .fontColor(this.sceneFromAi ? C_PRIMARY : C_AMBER)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.sceneFromAi ? C_PRIMARY_SOFT : '#F7E7D2')
              .borderRadius(8)
          }
          .width('100%')

          Text(this.selected!.desc)
            .fontSize(13)
            .fontColor(C_SUB)
            .width('100%')

          if (this.groups.length > 0) {
            Text(`共 ${this.groups.length} 组 · ${this.totalWords()} 词 · 点单词看详情，点 ＋ 加入生词本`)
              .fontSize(11)
              .fontColor(C_SUB)
              .width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })

        if (this.sceneLoading) {
          Text(this.groups.length > 0
            ? 'AI 正在重新生成本场景词汇…'
            : `AI 正在生成「${this.selected!.nameZh}」的分组词汇…首次约需 10–30 秒`)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(C_PRIMARY)
            .width('100%')
            .padding(12)
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
        }

        if (this.sceneError.length > 0) {
          Column({ space: 8 }) {
            Text(this.sceneError)
              .fontSize(12)
              .fontColor('#9B3B2E')
              .width('100%')
            Row({ space: 8 }) {
              Button(this.sceneLoading ? '重试中…' : '重试')
                .height(34)
                .fontSize(12)
                .backgroundColor(C_PRIMARY)
                .fontColor(Color.White)
                .enabled(!this.sceneLoading)
                .onClick(() => {
                  this.retryScene();
                })
              if (this.fromAi && ApiClient.isLoggedIn() && this.selected !== null) {
                Text('AI 换一批')
                  .fontSize(12)
                  .fontColor(C_PRIMARY)
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(C_PRIMARY_SOFT)
                  .borderRadius(8)
                  .onClick(() => {
                    if (!this.sceneLoading && this.selected !== null) {
                      this.sceneFromAi = true;
                      this.loadSceneWords(this.selected, true);
                    }
                  })
              }
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#F6DEDB')
          .borderRadius(12)
        }

        if (this.sceneLoading && this.groups.length === 0) {
          Column({ space: 8 }) {
            Text('正在按子情境分组整理单词、释义与例句…')
              .fontSize(13)
              .fontColor(C_SUB)
            Text('生成完成后会缓存，下次进入立即显示；也可以先返回查看其它场景。')
              .fontSize(11)
              .fontColor(C_SUB)
          }
          .width('100%')
          .padding(20)
          .backgroundColor(C_CARD)
          .borderRadius(14)
          .border({ width: 1, color: C_LINE })
        }

        ForEach(this.groups, (g: SceneGroupView, gi: number) => {
          Column({ space: 2 }) {
            Row({ space: 6 }) {
              Text(`${gi + 1}`)
                .fontSize(11)
                .fontColor(C_PRIMARY)
                .textAlign(TextAlign.Center)
                .width(20)
                .height(20)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(10)
              Text(g.title)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_PRIMARY)
              Blank()
              Text(`${g.words.length} 词`)
                .fontSize(11)
                .fontColor(C_SUB)
            }
            .width('100%')
            .padding({ bottom: 4 })

            if (g.hint.length > 0) {
              Text(g.hint)
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
                .padding({ bottom: 4 })
            }

            ForEach(g.words, (w: SceneWordView, wi: number) => {
              if (wi > 0) {
                Divider()
                  .color(C_LINE)
              }
              this.WordRow(w)
            }, (w: SceneWordView, wi: number) => `${gi}-${wi}-${w.word}`)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        }, (g: SceneGroupView, gi: number) => `${gi}-${g.title}-${g.words.length}`)

        Text('学习建议：先按组浏览一遍并听发音，把不熟的词加入生词本；再点单词查看联想词网与 AI 多条例句，'
          + '最后到「待复习」里按遗忘曲线巩固。')
          .fontSize(11)
          .lineHeight(17)
          .fontColor(C_SUB)
          .width('100%')
        Text('')
          .height(8)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6 })
    }
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            this.goBack();
          })
        if (this.selected === null) {
          Text('场景词汇')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
        } else {
          Text(`${this.selected!.icon} ${this.selected!.nameZh}`)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        Blank()
        if (this.selected === null) {
          if (this.loggedIn) {
            Text(this.catalogLoading ? '生成中…' : (this.fromAi ? 'AI 换一批' : 'AI 生成'))
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(12)
              .onClick(() => {
                if (!this.catalogLoading) {
                  this.loadCatalog(this.fromAi);
                }
              })
          }
        } else if (this.loggedIn && this.sceneFromAi) {
          Text(this.sceneLoading ? '生成中…' : '换一批')
            .fontSize(12)
            .fontColor(C_PRIMARY)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              if (!this.sceneLoading && this.selected !== null) {
                this.loadSceneWords(this.selected, true);
              }
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 8 })

      if (this.selected === null) {
        this.SceneList()
      } else {
        this.SceneDetail()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
