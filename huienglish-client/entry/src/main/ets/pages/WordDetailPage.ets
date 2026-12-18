import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DictStore } from '../core/dict/DictStore';
import { stripPunctuation } from '../core/dict/Lemmatizer';
import {
  AssocCandidate,
  emptyWordAssocLayers,
  LocalWordAssoc,
  mergeAiLayers,
  WordAssocLayers
} from '../core/dict/WordAssoc';
import { ApiClient, WordExampleItem } from '../core/http/ApiClient';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { RootEntry, VocabView, WordEntry } from '../core/model/Types';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_AMBER: string = '#B9722A';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';

interface WordDetailParams {
  wordId: number;
  /** 逐层联想路径：从上一个词进入到当前词的链路 */
  path?: string[];
  /** 浏览来源：cet4 / cet6 / vocab / demo / all，决定左右滑动切换词序 */
  source?: string;
}

interface PracticeNavParams {
  word: string;
  wordId: number;
  gloss: string;
  sceneKey: string;
}

/** 例句分词：display 保留原样（含标点），word 为去标点后的查词词形（空串表示纯标点/空白） */
interface ExampleToken {
  display: string;
  word: string;
}

/** 单层联想词块：标题 + 说明 + 可点词卡（AI 未收录词标记为琥珀色，点击给出释义提示） */
@Component
struct AssocLayerBlock {
  @Prop title: string = '';
  @Prop hint: string = '';
  @Prop items: AssocCandidate[] = [];
  @Prop accent: string = '#1F6F5C';
  onPick: (item: AssocCandidate) => void = (item: AssocCandidate): void => {
  };

  private glossOf(item: AssocCandidate): string {
    let text: string = item.gloss.length > 0 ? item.gloss : item.meaningZh;
    if (text.length === 0) {
      return '暂无释义';
    }
    if (text.length > 26) {
      text = `${text.substring(0, 26)}…`;
    }
    return text;
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Text(this.title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.accent)
        Text(this.hint)
          .fontSize(11)
          .fontColor('#6B7A74')
      }
      .width('100%')

      if (this.items.length === 0) {
        Text('暂无联想词（联网后由 AI 词网补充）')
          .fontSize(11)
          .fontColor('#6B7A74')
          .width('100%')
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.items, (item: AssocCandidate) => {
            Column({ space: 2 }) {
              Row({ space: 4 }) {
                Text(item.word)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(item.exists ? this.accent : '#B9722A')
                if (item.exists && item.phoneticUk.length > 0) {
                  Text(item.phoneticUk)
                    .fontSize(9)
                    .fontColor('#6B7A74')
                    .maxLines(1)
                }
              }
              Text(this.glossOf(item))
                .fontSize(10)
                .fontColor('#6B7A74')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 150 })
            }
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(item.exists ? '#E7F1ED' : '#F7E7D2')
            .borderRadius(10)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.onPick(item);
            })
          }, (item: AssocCandidate) => `${item.word}-${item.source}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }
}

/**
 * 单词详情页：发音、释义、词根词缀、同根词、例句（含来源标注）与加入生词本。
 * 从四六级词库列表、首页查词结果、生词本列表进入。
 */
@Entry
@Component
struct WordDetailPage {
  @State word: WordEntry | null = null;
  @State root: RootEntry | null = null;
  @State siblings: WordEntry[] = [];
  @State added: boolean = false;
  @State loaded: boolean = false;
  @State assocLayers: WordAssocLayers = emptyWordAssocLayers();
  @State assocLoading: boolean = false;
  @State assocAi: boolean = false;
  @State pathWords: string[] = [];
  @State aiExamples: WordExampleItem[] = [];
  @State examplesLoading: boolean = false;
  @State examplesError: string = '';
  @State examplesCached: boolean = false;
  /** 例句点词弹出框：当前查词词条与高亮词形 */
  @State selected: WordEntry | null = null;
  @State activeWord: string = '';
  @State selectedSentence: string = '';
  @State selectedAdded: boolean = false;
  /** 左右滑动切换：当前词在来源列表中的位置与总数 */
  @State navIndex: number = -1;
  @State navTotal: number = 0;
  private ctx: common.UIAbilityContext | null = null;
  private studyStart: number = 0;
  private dict: DictStore = DictStore.get();
  private source: string = 'all';
  private navIds: number[] = [];
  /** 请求序号：切换单词后丢弃旧词尚未返回的 AI 联想 / 例句结果 */
  private requestSeq: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    this.studyStart = Date.now();
    if (!this.dict.isLoaded()) {
      this.dict.load(this.ctx);
    }
    let wordId: number = 0;
    const params: WordDetailParams | undefined = router.getParams() as WordDetailParams | undefined;
    if (params !== undefined && params !== null) {
      if (params.wordId !== undefined) {
        wordId = params.wordId;
      }
      if (params.source !== undefined && params.source !== null && params.source.length > 0) {
        this.source = params.source;
      }
      if (params.path !== undefined && params.path !== null) {
        for (const p of params.path) {
          if (this.pathWords.length < 10) {
            this.pathWords.push(p);
          }
        }
      }
    }
    this.showWord(wordId, false);
    this.resolveNavIds(wordId);
  }

  /** 切换展示的单词（首次进入 / 左右滑动 / 边界提示），并重置该词相关 AI 状态 */
  private showWord(wordId: number, resetPath: boolean): void {
    this.requestSeq += 1;
    this.clearPopup();
    const w: WordEntry | null = this.dict.getById(wordId);
    this.word = w;
    this.loaded = true;
    this.added = false;
    this.root = null;
    this.siblings = [];
    this.assocLayers = emptyWordAssocLayers();
    this.assocAi = false;
    this.assocLoading = false;
    this.aiExamples = [];
    this.examplesError = '';
    this.examplesLoading = false;
    this.examplesCached = false;
    if (resetPath) {
      this.pathWords = [];
    }
    if (w !== null) {
      if (w.rootId > 0) {
        this.root = this.dict.getRoot(w.rootId);
        const members: WordEntry[] = this.dict.rootMembers(w.rootId, w.id >= 10001);
        const list: WordEntry[] = [];
        for (const m of members) {
          if (m.id !== w.id && list.length < 8) {
            list.push(m);
          }
        }
        this.siblings = list;
      }
      this.assocLayers = LocalWordAssoc.compute(this.dict, w);
      this.loadAiAssoc(this.dict, w, this.requestSeq);
    }
  }

  /** 按来源解析可切换的词序：四六级词表 / 生词本 / 精讲词 / 全词库 */
  private async resolveNavIds(currentId: number): Promise<void> {
    let ids: number[] = [];
    if (this.source === 'cet4' || this.source === 'cet6') {
      for (const w of this.dict.cetList(this.source)) {
        ids.push(w.id);
      }
    } else if (this.source === 'vocab') {
      if (this.ctx !== null) {
        try {
          const views: VocabView[] = await VocabStore.listVocab(this.ctx);
          for (const v of views) {
            ids.push(v.row.wordId);
          }
        } catch (e) {
          console.warn(`resolveNavIds vocab failed: ${JSON.stringify(e)}`);
        }
      }
    } else if (this.source === 'demo') {
      for (const w of this.dict.demoList()) {
        ids.push(w.id);
      }
    } else {
      for (const w of this.dict.allWordsSorted()) {
        ids.push(w.id);
      }
    }
    // 当前词不在来源列表中（如从生词本页经联想跳到未收藏词）：退回全词库顺序，避免左右滑动失效
    let index: number = ids.indexOf(currentId);
    if (index < 0 && this.source !== 'all' && this.dict.getById(currentId) !== null) {
      const all: number[] = [];
      for (const w of this.dict.allWordsSorted()) {
        all.push(w.id);
      }
      ids = all;
      index = ids.indexOf(currentId);
    }
    this.navIds = ids;
    this.navTotal = ids.length;
    this.navIndex = index;
  }

  private canGoPrev(): boolean {
    return this.navIndex > 0 && this.navTotal > 1;
  }

  private canGoNext(): boolean {
    return this.navIndex >= 0 && this.navIndex < this.navTotal - 1;
  }

  /** 切换到来源列表中的上一个（delta=-1）或下一个（delta=1）单词 */
  private goSiblingWord(delta: number): void {
    if (this.navTotal <= 1 || this.navIndex < 0) {
      return;
    }
    const target: number = this.navIndex + delta;
    if (target < 0 || target >= this.navIds.length) {
      promptAction.showToast({ message: delta < 0 ? '已经是第一个单词' : '已经是最后一个单词' });
      return;
    }
    this.navIndex = target;
    this.showWord(this.navIds[target], true);
    this.scroller.scrollEdge(Edge.Top);
  }

  /** 左右滑动：右滑看上一个、左滑看下一个；弹层打开时不响应，避免误切词 */
  private onDetailSwipe(event: GestureEvent): void {
    if (this.selected !== null || this.word === null || this.navTotal <= 1) {
      return;
    }
    if (event.angle > -90 && event.angle < 90) {
      this.goSiblingWord(-1);
    } else {
      this.goSiblingWord(1);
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

  /** 先展示本地词网，再请求后端 AI 联想词覆盖；未登录/离线/失败时保留本地结果 */
  private async loadAiAssoc(dict: DictStore, word: WordEntry, seq: number): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      if (seq === this.requestSeq) {
        this.assocAi = false;
      }
      return;
    }
    const local: WordAssocLayers = LocalWordAssoc.compute(dict, word);
    this.assocLoading = true;
    try {
      const res = await ApiClient.getWordAssoc(word.spelling);
      if (seq !== this.requestSeq || this.word === null || this.word.id !== word.id) {
        return;
      }
      this.assocLayers = mergeAiLayers(res, dict, word.spelling, local);
      this.assocAi = true;
    } catch (e) {
      if (seq === this.requestSeq) {
        this.assocAi = false;
      }
      const err: Error = e as Error;
      console.warn(`word assoc api failed: ${err.message}`);
    } finally {
      if (seq === this.requestSeq) {
        this.assocLoading = false;
      }
    }
  }

  /** 让 AI 生成多条例句；refresh=true 强制重新生成并覆盖服务端缓存 */
  private async loadAiExamples(refresh: boolean): Promise<void> {
    if (this.word === null || this.examplesLoading) {
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.examplesError = '请先登录后再使用 AI 例句';
      return;
    }
    const targetId: number = this.word.id;
    const spelling: string = this.word.spelling;
    const seq: number = this.requestSeq;
    this.examplesLoading = true;
    this.examplesError = '';
    try {
      const res = await ApiClient.getWordExamples(spelling, 5, refresh);
      if (seq !== this.requestSeq || this.word === null || this.word.id !== targetId) {
        return;
      }
      this.aiExamples = res.examples;
      this.examplesCached = res.cached;
      // 仅新生成的例句计入学习报表，命中缓存不重复计数
      if (!res.cached && res.examples.length > 0 && this.ctx !== null) {
        VocabStore.bumpDailyCounter(this.ctx, 'ai_example_count', res.examples.length);
      }
    } catch (e) {
      if (seq !== this.requestSeq || this.word === null || this.word.id !== targetId) {
        return;
      }
      const err: Error = e as Error;
      this.examplesError = `AI 例句生成失败：${err.message}`;
    } finally {
      if (seq === this.requestSeq) {
        this.examplesLoading = false;
      }
    }
  }

  /** 判断例句中的单词是否为当前目标词（含 -s/-ed/-ing/-er/-est 等常见变化） */
  private isTargetForm(token: string, spelling: string): boolean {
    let t: string = token.toLowerCase();
    const edges: string = '.,!?;:"\'()[]{}“”‘’—–-';
    while (t.length > 0 && edges.includes(t.charAt(0))) {
      t = t.substring(1);
    }
    while (t.length > 0 && edges.includes(t.charAt(t.length - 1))) {
      t = t.substring(0, t.length - 1);
    }
    if (t.length === 0) {
      return false;
    }
    const w: string = spelling.toLowerCase();
    if (t === w) {
      return true;
    }
    if (w.length < 3) {
      return false;
    }
    if (t.startsWith(w)) {
      return true;
    }
    if (w.endsWith('e') && t.startsWith(w.substring(0, w.length - 1))) {
      return true;
    }
    if (w.endsWith('y') && w.length > 2 && t.startsWith(`${w.substring(0, w.length - 1)}i`)) {
      return true;
    }
    const last: string = w.charAt(w.length - 1);
    if ('bcdfghjklmnpqrstvwxz'.includes(last) && t.startsWith(`${w}${last}`)) {
      return true;
    }
    return false;
  }

  /** 把例句按空白拆成可点击单词（保留原样显示，另存去标点词形用于查词） */
  private tokenizeExample(text: string): ExampleToken[] {
    const parts: string[] = text.split(/\s+/);
    const out: ExampleToken[] = [];
    for (const part of parts) {
      if (part.length === 0) {
        continue;
      }
      out.push({ display: part, word: stripPunctuation(part) });
    }
    return out;
  }

  /** 例句中单词高亮：命中当前弹出框查词（优先）或目标词及其词形变化 */
  private isTokenHighlighted(token: ExampleToken, spelling: string): boolean {
    if (token.word.length === 0) {
      return false;
    }
    if (this.activeWord.length > 0 && token.word.toLowerCase() === this.activeWord) {
      return true;
    }
    return this.isTargetForm(token.word, spelling);
  }

  /** 点击例句中的单词：弹出词卡（含释义/例句/加入生词本），再点同一词或点空白关闭 */
  private onTapExampleWord(token: ExampleToken, sentence: string): void {
    if (token.word.length === 0) {
      this.clearPopup();
      return;
    }
    const key: string = token.word.toLowerCase();
    if (this.selected !== null && this.activeWord === key) {
      this.clearPopup();
      return;
    }
    const dict: DictStore = DictStore.get();
    const hit: WordEntry | null = dict.lookup(token.word);
    if (hit === null) {
      promptAction.showToast({ message: `词库暂未收录：${token.word}` });
      return;
    }
    if (this.ctx !== null) {
      VocabStore.bumpDailyCounter(this.ctx, 'word_click_count', 1);
    }
    this.selected = hit;
    this.activeWord = key;
    this.selectedSentence = sentence;
    this.selectedAdded = false;
  }

  private clearPopup(): void {
    this.selected = null;
    this.activeWord = '';
    this.selectedSentence = '';
    this.selectedAdded = false;
  }

  private async addSelected(): Promise<void> {
    if (this.ctx === null || this.selected === null) {
      return;
    }
    const wordId: number = this.selected.id;
    try {
      const ok: boolean = await VocabStore.addWord(this.ctx, wordId, 'detail', this.selectedSentence);
      this.selectedAdded = true;
      if (ok) {
        SyncStore.syncSoon(this.ctx);
      }
      promptAction.showToast({ message: ok ? '已加入生词本' : '这个词已经在生词本里了' });
    } catch (e) {
      promptAction.showToast({ message: `加入失败：${(e as Error).message}` });
    }
  }

  private nextPath(): string[] {
    const out: string[] = [];
    for (const p of this.pathWords) {
      out.push(p);
    }
    if (this.word !== null) {
      out.push(this.word.spelling);
    }
    if (out.length > 10) {
      out.splice(0, out.length - 10);
    }
    return out;
  }

  private pathLabel(): string {
    const parts: string[] = [];
    for (const p of this.pathWords) {
      parts.push(p);
    }
    if (this.word !== null) {
      parts.push(this.word.spelling);
    }
    return parts.join(' › ');
  }

  private openWordById(wordId: number): void {
    const params: WordDetailParams = { wordId: wordId, path: this.nextPath(), source: this.source };
    router.pushUrl({ url: 'pages/WordDetailPage', params: params });
  }

  /** 点击联想词：本地未收录时提示 AI 中文释义，不跳转 */
  private onAssocTap(item: AssocCandidate): void {
    if (item.wordId <= 0) {
      const gloss: string = item.gloss.length > 0 ? item.gloss : (item.meaningZh.length > 0 ? item.meaningZh : '暂无释义');
      promptAction.showToast({ message: `本地词库未收录 ${item.word}：${gloss}` });
      return;
    }
    this.openWordById(item.wordId);
  }

  private async addWord(): Promise<void> {
    if (this.ctx === null || this.word === null) {
      return;
    }
    let channel: string = 'detail';
    if (this.word.examTag !== undefined && this.word.examTag!.length > 0) {
      channel = this.word.examTag!;
    }
    try {
      const added: boolean = await VocabStore.addWord(this.ctx, this.word.id, channel, '');
      this.added = true;
      if (added) {
        SyncStore.syncSoon(this.ctx);
      }
      promptAction.showToast({ message: added ? '已加入生词本' : '这个词已经在生词本里了' });
    } catch (e) {
      promptAction.showToast({ message: `加入失败：${(e as Error).message}` });
    }
  }

  private openSibling(w: WordEntry): void {
    this.openWordById(w.id);
  }

  private exampleSourceLabel(): string {
    if (this.word === null || this.word.exampleSource === undefined) {
      return '';
    }
    const src: string = this.word.exampleSource!;
    if (src === 'tatoeba') {
      return '例句来源：Tatoeba（CC-BY 2.0 FR）';
    }
    if (src.indexOf('ted') === 0) {
      return '例句来源：TED 演讲字幕（CC BY-NC-ND 4.0，非商业用途）';
    }
    return '';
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
  ClickableSentence(text: string, spelling: string) {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.tokenizeExample(text), (token: ExampleToken) => {
        Text(token.display)
          .fontSize(15)
          .lineHeight(24)
          .fontColor(this.isTokenHighlighted(token, spelling) ? C_PRIMARY : C_INK)
          .fontWeight(this.isTokenHighlighted(token, spelling) ? FontWeight.Bold : FontWeight.Normal)
          .backgroundColor(this.isTokenHighlighted(token, spelling) ? '#E7F1ED' : Color.Transparent)
          .borderRadius(4)
          .padding({ left: 2, right: 2 })
          .margin({ right: 3, bottom: 2 })
          .onClick(() => {
            this.onTapExampleWord(token, text);
          })
      }, (token: ExampleToken, i: number) => `${i}-${token.display}`)
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .onClick(() => {
            router.back();
          })
        Text('单词详情')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 6 })

      if (this.word !== null && this.navTotal > 1) {
        Row({ space: 8 }) {
          Text('‹ 上一个')
            .fontSize(13)
            .fontColor(this.canGoPrev() ? C_PRIMARY : '#B8C2BD')
            .padding({ left: 16, right: 6, top: 2, bottom: 4 })
            .onClick(() => {
              this.goSiblingWord(-1);
            })
          Blank()
          Text(this.navIndex >= 0 ? `${this.navIndex + 1} / ${this.navTotal} · 左右滑动切换` : '左右滑动切换单词')
            .fontSize(11)
            .fontColor(C_SUB)
          Blank()
          Text('下一个 ›')
            .fontSize(13)
            .fontColor(this.canGoNext() ? C_PRIMARY : '#B8C2BD')
            .padding({ left: 6, right: 16, top: 2, bottom: 4 })
            .onClick(() => {
              this.goSiblingWord(1);
            })
        }
        .width('100%')
        .padding({ bottom: 2 })
      }

      if (this.loaded && this.word === null) {
        Column({ space: 12 }) {
          Text('未找到该单词')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Text('词库内容包可能未更新，请重新安装应用或检查 cet.json / words.json')
            .fontSize(13)
            .fontColor(C_SUB)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(28)
      } else if (this.word !== null) {
        Scroll(this.scroller) {
          Column({ space: 12 }) {
            // 单词与释义
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(this.word!.spelling)
                  .fontSize(32)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C_PRIMARY)
                Blank()
                Button('🔊 发音')
                  .fontSize(13)
                  .height(34)
                  .backgroundColor('#E7F1ED')
                  .fontColor(C_PRIMARY)
                  .onClick(() => {
                    Pronouncer.speak(this.word!.spelling, 'en-GB');
                  })
              }
              .width('100%')

              if (this.word!.phoneticUk.length > 0 || this.word!.phoneticUs.length > 0) {
                Text(`${this.word!.phoneticUk}   ${this.word!.phoneticUs}`)
                  .fontSize(13)
                  .fontColor(C_SUB)
                  .width('100%')
              }

              Row({ space: 6 }) {
                if (this.word!.examTag !== undefined && this.word!.examTag!.length > 0) {
                  Text(this.word!.examTag === 'cet4' ? 'CET-4' : (this.word!.examTag === 'cet6' ? 'CET-6' : 'CET-4 / 6'))
                    .fontSize(11)
                    .fontColor(C_AMBER)
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .backgroundColor('#F7E7D2')
                    .borderRadius(8)
                }
                if (this.word!.pos.length > 0) {
                  Text(`[${this.word!.pos}]`)
                    .fontSize(12)
                    .fontColor(C_SUB)
                }
              }
              .width('100%')

              Text(this.word!.meaningZh)
                .fontSize(16)
                .fontColor(C_INK)
                .width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })

            // 词汇联想：形近 → 关联 → 同类 → 场景，逐层递进
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                this.SectionTag('词汇联想')
                Text('形近 → 关联 → 同类 → 场景')
                  .fontSize(11)
                  .fontColor(C_SUB)
                Blank()
                if (this.assocLoading) {
                  Text('AI 补充中…')
                    .fontSize(11)
                    .fontColor(C_SUB)
                } else if (this.assocAi) {
                  Text('AI 词网')
                    .fontSize(11)
                    .fontColor(C_PRIMARY)
                } else {
                  Text('本地词网')
                    .fontSize(11)
                    .fontColor(C_SUB)
                }
              }
              .width('100%')

              if (this.pathWords.length > 0) {
                Text(`联想路径：${this.pathLabel()}`)
                  .fontSize(11)
                  .fontColor(C_SUB)
                  .width('100%')
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              Text('点击任一联想词进入该词详情并继续展开下一层，返回键可逐层回看')
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')

              AssocLayerBlock({
                title: '① 形近词',
                hint: '拼写相近 · 易混淆',
                items: this.assocLayers.similar,
                accent: C_PRIMARY,
                onPick: (item: AssocCandidate): void => {
                  this.onAssocTap(item);
                }
              })
              AssocLayerBlock({
                title: '② 关联词',
                hint: '同词根 · 词族 · 搭配',
                items: this.assocLayers.related,
                accent: '#2F7D8C',
                onPick: (item: AssocCandidate): void => {
                  this.onAssocTap(item);
                }
              })
              AssocLayerBlock({
                title: '③ 同类词',
                hint: '同一语义类别 · 近反义',
                items: this.assocLayers.category,
                accent: C_AMBER,
                onPick: (item: AssocCandidate): void => {
                  this.onAssocTap(item);
                }
              })
              AssocLayerBlock({
                title: '④ 场景词',
                hint: '同一生活/话题场景',
                items: this.assocLayers.scene,
                accent: '#7A5C9E',
                onPick: (item: AssocCandidate): void => {
                  this.onAssocTap(item);
                }
              })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })

            // 词根与助记
            if (this.root !== null) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  this.SectionTag('词根')
                  Text(this.root!.rootText)
                    .fontSize(20)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(C_PRIMARY)
                  Blank()
                  Text(this.root!.meaningZh)
                    .fontSize(14)
                    .fontColor(C_INK)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')

                if (this.word!.mnemonic !== undefined && this.word!.mnemonic!.length > 0) {
                  Column({ space: 4 }) {
                    Text('词根词缀助记')
                      .fontSize(12)
                      .fontColor(C_SUB)
                      .width('100%')
                    Text(this.word!.mnemonic!)
                      .fontSize(14)
                      .fontColor(C_INK)
                      .width('100%')
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor('#F3F8F5')
                  .borderRadius(10)
                }

                if (this.root!.storyZh.length > 0) {
                  Text(this.root!.storyZh)
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .width('100%')
                }

                if (this.siblings.length > 0) {
                  Column({ space: 6 }) {
                    Text('同根词')
                      .fontSize(12)
                      .fontColor(C_SUB)
                      .width('100%')
                    Flex({ wrap: FlexWrap.Wrap }) {
                      ForEach(this.siblings, (item: WordEntry) => {
                        Text(item.spelling)
                          .fontSize(13)
                          .fontColor(C_PRIMARY)
                          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                          .backgroundColor('#E7F1ED')
                          .borderRadius(12)
                          .margin({ right: 8, bottom: 8 })
                          .onClick(() => {
                            this.openSibling(item);
                          })
                      }, (item: WordEntry) => `${item.id}`)
                    }
                    .width('100%')
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor(C_CARD)
              .borderRadius(16)
              .border({ width: 1, color: C_LINE })
            } else if (this.word!.mnemonic !== undefined && this.word!.mnemonic!.length > 0) {
              Column({ space: 6 }) {
                this.SectionTag('词根词缀助记')
                Text(this.word!.mnemonic!)
                  .fontSize(14)
                  .fontColor(C_INK)
                  .width('100%')
              }
              .width('100%')
              .padding(16)
              .backgroundColor(C_CARD)
              .borderRadius(16)
              .border({ width: 1, color: C_LINE })
            }

            // 例句：词典例句 + AI 生成多条例句
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                this.SectionTag('例句')
                Text(this.aiExamples.length > 0 ? `AI 例句 ${this.aiExamples.length} 条` : '词典例句')
                  .fontSize(11)
                  .fontColor(C_SUB)
                Blank()
                if (this.examplesLoading) {
                  Text('AI 生成中…')
                    .fontSize(12)
                    .fontColor(C_SUB)
                } else if (ApiClient.isLoggedIn()) {
                  Text(this.aiExamples.length > 0 ? '换一批' : 'AI 生成多条例句')
                    .fontSize(12)
                    .fontColor(C_PRIMARY)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor('#E7F1ED')
                    .borderRadius(10)
                    .onClick(() => {
                      this.loadAiExamples(this.aiExamples.length > 0);
                    })
                } else {
                  Text('登录后可用 AI 例句')
                    .fontSize(11)
                    .fontColor(C_SUB)
                }
              }
              .width('100%')

              if (this.word!.example.length > 0) {
                Column({ space: 4 }) {
                  Row() {
                    Text('词典例句')
                      .fontSize(11)
                      .fontColor(C_SUB)
                    Blank()
                    Text('🔊 听例句')
                      .fontSize(12)
                      .fontColor(C_PRIMARY)
                      .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                      .onClick(() => {
                        Pronouncer.speak(this.word!.example, 'en-US');
                      })
                  }
                  .width('100%')

                  this.ClickableSentence(this.word!.example, this.word!.spelling)
                  if (this.word!.exampleZh.length > 0) {
                    Text(this.word!.exampleZh)
                      .fontSize(13)
                      .fontColor(C_SUB)
                      .width('100%')
                  }
                  if (this.exampleSourceLabel().length > 0) {
                    Text(this.exampleSourceLabel())
                      .fontSize(10)
                      .fontColor(C_SUB)
                      .opacity(0.8)
                      .width('100%')
                  }
                }
                .width('100%')
              } else if (this.aiExamples.length === 0 && !this.examplesLoading) {
                Text('该词暂无词典例句，可点击右上角让 AI 生成多条例句')
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .width('100%')
              }

              if (this.examplesError.length > 0) {
                Text(this.examplesError)
                  .fontSize(12)
                  .fontColor(C_AMBER)
                  .width('100%')
              }

              if (this.aiExamples.length > 0) {
                Column({ space: 8 }) {
                  Row({ space: 6 }) {
                    Text(this.examplesCached ? 'AI 例句（已缓存）' : 'AI 例句')
                      .fontSize(11)
                      .fontColor(C_PRIMARY)
                    Text('不同词义 / 搭配 / 场景')
                      .fontSize(10)
                      .fontColor(C_SUB)
                    Blank()
                  }
                  .width('100%')

                  ForEach(this.aiExamples, (item: WordExampleItem, index: number) => {
                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(`${index + 1}`)
                          .fontSize(11)
                          .fontColor(C_PRIMARY)
                          .width(18)
                          .height(18)
                          .textAlign(TextAlign.Center)
                          .backgroundColor('#E7F1ED')
                          .borderRadius(9)
                        if (item.scene.length > 0) {
                          Text(item.scene)
                            .fontSize(10)
                            .fontColor(C_AMBER)
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .backgroundColor('#F7E7D2')
                            .borderRadius(8)
                        }
                        Blank()
                        Text('🔊')
                          .fontSize(13)
                          .fontColor(C_PRIMARY)
                          .padding({ left: 8, right: 4, top: 2, bottom: 2 })
                          .onClick(() => {
                            Pronouncer.speak(item.en, 'en-US');
                          })
                      }
                      .width('100%')

                      this.ClickableSentence(item.en, this.word!.spelling)

                      if (item.zh.length > 0) {
                        Text(item.zh)
                          .fontSize(13)
                          .lineHeight(20)
                          .fontColor(C_SUB)
                          .width('100%')
                      }
                    }
                    .width('100%')
                    .padding(10)
                    .backgroundColor('#F3F8F5')
                    .borderRadius(10)
                  }, (item: WordExampleItem, index: number) => `${index}-${item.en}`)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })

            Button('✍️ 用它造句 · AI 批改')
              .width('100%')
              .height(46)
              .fontSize(15)
              .backgroundColor('#F7E7D2')
              .fontColor(C_AMBER)
              .margin({ top: 4, bottom: 8 })
              .onClick(() => {
                const params: PracticeNavParams = {
                  word: this.word!.spelling,
                  wordId: this.word!.id,
                  gloss: this.word!.meaningZh,
                  sceneKey: ''
                };
                router.pushUrl({ url: 'pages/PracticePage', params: params });
              })

            Button(this.added ? '已在生词本 · 再点更新' : '加入生词本')
              .width('100%')
              .height(46)
              .fontSize(15)
              .backgroundColor(this.added ? '#C9D3CF' : C_PRIMARY)
              .fontColor(Color.White)
              .onClick(() => {
                this.addWord();
              })
              .margin({ top: 4, bottom: 16 })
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
    .gesture(
      SwipeGesture({ direction: SwipeDirection.Horizontal, speed: 160 })
        .onAction((event: GestureEvent) => {
          this.onDetailSwipe(event);
        })
    )

      if (this.selected !== null) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#1F2A2633')
          .onClick(() => {
            this.clearPopup();
          })
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.selected!.spelling)
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
            if (this.selected!.phoneticUk.length > 0) {
              Text(this.selected!.phoneticUk)
                .fontSize(13)
                .fontColor(C_SUB)
            }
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
                this.clearPopup();
              })
          }
          .width('100%')

          Text((this.selected!.pos.length > 0 ? `[${this.selected!.pos}] ` : '') + this.selected!.meaningZh)
            .fontSize(16)
            .fontColor(C_INK)
            .width('100%')

          if (this.selected!.example.length > 0) {
            Column({ space: 4 }) {
              Text('例句（点单词可继续查词）')
                .fontSize(11)
                .fontColor(C_SUB)
                .width('100%')
              this.ClickableSentence(this.selected!.example, this.selected!.spelling)
            }
            .width('100%')
          }

          Button(this.selectedAdded ? '已加入生词本' : '加入生词本')
            .width('100%')
            .height(42)
            .fontSize(14)
            .backgroundColor(this.selectedAdded ? '#C9D3CF' : C_AMBER)
            .fontColor(Color.White)
            .onClick(() => {
              if (!this.selectedAdded) {
                this.addSelected();
              }
            })
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 14, bottom: 22 })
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
