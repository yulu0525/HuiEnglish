import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { RootEntry, WordEntry } from '../model/Types';
import { contractionBase, lemmaCandidates, normalizeApostrophe } from './Lemmatizer';

/**
 * 词库常驻内存：
 * - words.json：演示/精讲词（带例句、词根），40 词
 * - cet.json：四六级词库 + 基础/常用词（ECDICT + 开源分级词库），约 1.1 万词
 * HashMap O(1) 查词；带 lemma 反查兜底。
 */
export class DictStore {
  private static instance: DictStore | null = null;
  private byWord: Map<string, WordEntry> = new Map<string, WordEntry>();
  private byLemma: Map<string, WordEntry> = new Map<string, WordEntry>();
  private byId: Map<number, WordEntry> = new Map<number, WordEntry>();
  private roots: Map<number, RootEntry> = new Map<number, RootEntry>();
  private demoWords: WordEntry[] = [];
  private cetWords: WordEntry[] = [];
  private sortedWords: WordEntry[] = [];
  private loaded: boolean = false;

  static get(): DictStore {
    if (DictStore.instance === null) {
      DictStore.instance = new DictStore();
    }
    return DictStore.instance;
  }

  isLoaded(): boolean {
    return this.loaded;
  }

  load(ctx: common.Context): void {
    if (this.loaded) {
      return;
    }
    try {
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('words.json');
      const list: WordEntry[] = JSON.parse(decoder.decodeToString(bytes)) as WordEntry[];
      for (const item of list) {
        this.demoWords.push(item);
        this.indexWord(item);
      }
      const rootBytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('roots.json');
      const roots: RootEntry[] = JSON.parse(decoder.decodeToString(rootBytes)) as RootEntry[];
      for (const r of roots) {
        this.roots.set(r.id, r);
      }
      this.loadCet(ctx, decoder);
    } catch (e) {
      console.error(`DictStore load failed: ${JSON.stringify(e)}`);
    }
    this.loaded = true;
  }

  private loadCet(ctx: common.Context, decoder: util.TextDecoder): void {
    try {
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('cet.json');
      const list: WordEntry[] = JSON.parse(decoder.decodeToString(bytes)) as WordEntry[];
      for (const item of list) {
        this.cetWords.push(item);
        // 演示词优先占据 byWord（例句更完整）
        if (!this.byWord.has(item.spelling.toLowerCase())) {
          this.byWord.set(item.spelling.toLowerCase(), item);
        }
        this.byId.set(item.id, item);
      }
      console.info(`[DictStore] 四六级词库载入 ${list.length} 词`);
    } catch (e) {
      console.warn(`[DictStore] 未载入 cet.json：${JSON.stringify(e)}`);
    }
  }

  private indexWord(item: WordEntry): void {
    this.byWord.set(item.spelling.toLowerCase(), item);
    this.byId.set(item.id, item);
    if (item.lemma !== undefined && item.lemma.length > 0) {
      this.byLemma.set(item.lemma.toLowerCase(), item);
    }
  }

  lookup(raw: string): WordEntry | null {
    const word: string = normalizeApostrophe(raw.toLowerCase().trim());
    if (word.length === 0) {
      return null;
    }
    const hit: WordEntry | null = this.lookupExact(word);
    if (hit !== null) {
      return hit;
    }
    // 缩合词/所有格兜底：don't -> do，it's -> it，students' -> students
    const base: string = contractionBase(word);
    if (base.length > 0 && base !== word) {
      return this.lookupExact(base);
    }
    return null;
  }

  private lookupExact(word: string): WordEntry | null {
    const direct: WordEntry | undefined = this.byWord.get(word);
    if (direct !== undefined) {
      return direct;
    }
    const candidates: string[] = lemmaCandidates(word);
    for (const c of candidates) {
      const hit: WordEntry | undefined = this.byWord.get(c);
      if (hit !== undefined) {
        return hit;
      }
      const lemmaHit: WordEntry | undefined = this.byLemma.get(c);
      if (lemmaHit !== undefined) {
        return lemmaHit;
      }
    }
    const lemmaDirect: WordEntry | undefined = this.byLemma.get(word);
    return lemmaDirect !== undefined ? lemmaDirect : null;
  }

  getById(id: number): WordEntry | null {
    const w: WordEntry | undefined = this.byId.get(id);
    return w !== undefined ? w : null;
  }

  getRoot(rootId: number): RootEntry | null {
    const r: RootEntry | undefined = this.roots.get(rootId);
    return r !== undefined ? r : null;
  }

  /** 某词根下的同根词；cetOnly=true 时只返回四六级词（id>=10001） */
  rootMembers(rootId: number, cetOnly: boolean): WordEntry[] {
    const out: WordEntry[] = [];
    const root: RootEntry | undefined = this.roots.get(rootId);
    if (root === undefined || root.rootWordIds === undefined) {
      return out;
    }
    for (const id of root.rootWordIds) {
      if (cetOnly && id < 10001) {
        continue;
      }
      const w: WordEntry | undefined = this.byId.get(id);
      if (w !== undefined) {
        out.push(w);
      }
    }
    return out;
  }

  allWords(): WordEntry[] {
    const out: WordEntry[] = [];
    this.byWord.forEach((v: WordEntry) => {
      out.push(v);
    });
    return out;
  }

  count(): number {
    return this.byWord.size;
  }

  /** 四六级词库中属于该考试（cet4 / cet6）的词，按词频从高到低排列 */
  cetList(exam: string): WordEntry[] {
    const out: WordEntry[] = [];
    for (const w of this.cetWords) {
      if (w.examTag !== undefined && w.examTag.indexOf(exam) >= 0) {
        out.push(w);
      }
    }
    return out;
  }

  cetCount(exam: string): number {
    let n: number = 0;
    for (const w of this.cetWords) {
      if (w.examTag !== undefined && w.examTag.indexOf(exam) >= 0) {
        n += 1;
      }
    }
    return n;
  }

  /** 每日一词候选数量（带例句的精讲演示词） */
  dailyWordCount(): number {
    return this.demoWords.length;
  }

  /**
   * 每日一词：优先从带例句的演示词里取，按日期取模保证同一天稳定；
   * offset 为当日“换一个”的偏移量，可继续向后轮换。
   */
  dailyWordByOffset(offset: number): WordEntry | null {
    if (this.demoWords.length === 0) {
      return null;
    }
    const now: Date = new Date();
    const dayIndex: number = Math.floor(now.getTime() / 86400000);
    const n: number = this.demoWords.length;
    const idx: number = (((dayIndex + offset) % n) + n) % n;
    return this.demoWords[idx];
  }

  dailyWord(): WordEntry | null {
    return this.dailyWordByOffset(0);
  }

  /** 全部词按 id 排序后的稳定列表（详情页左右滑动按词库顺序切换） */
  allWordsSorted(): WordEntry[] {
    if (this.sortedWords.length === 0) {
      const list: WordEntry[] = this.allWords();
      list.sort((a: WordEntry, b: WordEntry) => a.id - b.id);
      this.sortedWords = list;
    }
    return this.sortedWords;
  }

  /** 演示/精讲词列表（带例句、词根） */
  demoList(): WordEntry[] {
    return this.demoWords;
  }
}
