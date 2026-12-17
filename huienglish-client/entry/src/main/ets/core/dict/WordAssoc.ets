import { DictStore } from './DictStore';
import { WordEntry } from '../model/Types';
import { WordAssocApiResult, WordAssocItem } from '../http/ApiClient';

/** 联想词条目（本地算法或 AI 结果统一结构；wordId=0 表示本地词库未收录） */
export interface AssocCandidate {
  word: string;
  wordId: number;
  meaningZh: string;
  phoneticUk: string;
  gloss: string;
  source: string;
  exists: boolean;
}

export interface WordAssocLayers {
  similar: AssocCandidate[];
  related: AssocCandidate[];
  category: AssocCandidate[];
  scene: AssocCandidate[];
}

const STOP_WORDS: Set<string> = new Set<string>([
  'the', 'a', 'an', 'and', 'or', 'but', 'if', 'of', 'to', 'in', 'on', 'at', 'for', 'with', 'from', 'by',
  'is', 'are', 'am', 'was', 'were', 'be', 'been', 'being', 'do', 'does', 'did', 'have', 'has', 'had',
  'will', 'would', 'can', 'could', 'should', 'may', 'might', 'must', 'this', 'that', 'these', 'those',
  'it', 'its', 'he', 'she', 'they', 'we', 'you', 'i', 'his', 'her', 'their', 'our', 'your', 'my',
  'not', 'no', 'so', 'as', 'than', 'too', 'very', 'also', 'only', 'just', 'more', 'most', 'some', 'any',
  'there', 'here', 'when', 'where', 'what', 'who', 'how', 'why', 'which', 'into', 'about', 'over', 'up', 'out'
]);

function emptyLayers(): WordAssocLayers {
  return { similar: [], related: [], category: [], scene: [] };
}

function fromWord(w: WordEntry): AssocCandidate {
  return {
    word: w.spelling,
    wordId: w.id,
    meaningZh: w.meaningZh,
    phoneticUk: w.phoneticUk,
    gloss: '',
    source: 'local',
    exists: true
  };
}

function shortWord(text: string): string {
  const s: string = text.trim();
  return s.length > 0 ? s : '';
}

/** 去掉标点并转小写，用于例句场景词提取 */
function cleanToken(raw: string): string {
  let s: string = raw.trim().toLowerCase();
  const edges: string = '.,!?;:"\'()[]{}“”‘’—–-';
  while (s.length > 0 && edges.includes(s.charAt(0))) {
    s = s.substring(1);
  }
  while (s.length > 0 && edges.includes(s.charAt(s.length - 1))) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/** 从中文释义中提取 2-6 字的关键词，用于同类词召回 */
function meaningKeywords(meaning: string, pos: string): string[] {
  const out: string[] = [];
  let text: string = meaning.trim();
  // 去掉开头的词性前缀（n. / vt.& vi. / adj. 等）
  for (let guard: number = 0; guard < 3 && text.length > 0; guard++) {
    const ch: string = text.charAt(0).toLowerCase();
    if (ch >= 'a' && ch <= 'z' || ch === '&' || ch === '.' || ch === ' ') {
      text = text.substring(1);
    } else {
      break;
    }
  }
  if (pos.length > 0 && text.startsWith(`${pos}.`)) {
    text = text.substring(pos.length + 1).trim();
  }
  const pieces: string[] = text.split(/[,，;；、/|()（）\s]+/);
  for (const piece of pieces) {
    let token: string = piece.trim();
    if (token.length > 12) {
      token = token.substring(0, 12);
    }
    if (token.length < 2) {
      continue;
    }
    if (STOP_WORDS.has(token)) {
      continue;
    }
    if (!out.includes(token)) {
      out.push(token);
    }
    if (out.length >= 8) {
      break;
    }
  }
  return out;
}

function commonPrefix(a: string, b: string): number {
  const n: number = Math.min(a.length, b.length);
  let i: number = 0;
  while (i < n && a.charAt(i) === b.charAt(i)) {
    i++;
  }
  return i;
}

/** 编辑距离（带阈值剪枝；超过 max 直接返回 max+1） */
function editDistance(a: string, b: string, max: number): number {
  const la: number = a.length;
  const lb: number = b.length;
  if (Math.abs(la - lb) > max) {
    return max + 1;
  }
  let prev: number[] = [];
  let cur: number[] = [];
  for (let j: number = 0; j <= lb; j++) {
    prev.push(j);
  }
  for (let i: number = 1; i <= la; i++) {
    cur = [i];
    let rowMin: number = i;
    for (let j: number = 1; j <= lb; j++) {
      const cost: number = a.charAt(i - 1) === b.charAt(j - 1) ? 0 : 1;
      let v: number = prev[j - 1] + cost;
      const del: number = prev[j] + 1;
      const ins: number = cur[j - 1] + 1;
      if (del < v) {
        v = del;
      }
      if (ins < v) {
        v = ins;
      }
      cur.push(v);
      if (v < rowMin) {
        rowMin = v;
      }
    }
    if (rowMin > max) {
      return max + 1;
    }
    prev = cur;
  }
  return prev[lb];
}

export class LocalWordAssoc {

  /** 离线兜底：本地计算形近词、关联词、同类词、场景词 */
  static compute(dict: DictStore, word: WordEntry): WordAssocLayers {
    const layers: WordAssocLayers = emptyLayers();
    layers.similar = LocalWordAssoc.computeSimilar(dict, word);
    layers.related = LocalWordAssoc.computeRelated(dict, word, layers.similar);
    layers.category = LocalWordAssoc.computeCategory(dict, word, layers.related);
    layers.scene = LocalWordAssoc.computeScene(dict, word, layers.category);
    return layers;
  }

  private static computeSimilar(dict: DictStore, word: WordEntry): AssocCandidate[] {
    const target: string = word.spelling.toLowerCase();
    const maxDist: number = target.length >= 6 ? 2 : 1;
    const scored: number[] = [];
    const candidates: WordEntry[] = [];
    const all: WordEntry[] = dict.allWords();
    for (const w of all) {
      if (w.id === word.id) {
        continue;
      }
      const s: string = w.spelling.toLowerCase();
      if (s.length < 2 || Math.abs(s.length - target.length) > 2) {
        continue;
      }
      const d: number = editDistance(target, s, maxDist);
      if (d > maxDist) {
        continue;
      }
      let score: number = d * 100 + Math.abs(s.length - target.length) * 12;
      if (s.charAt(0) !== target.charAt(0)) {
        score += 20;
      }
      if (s.charAt(1) === target.charAt(1)) {
        score -= 6;
      }
      const rank: number = w.freqRank > 0 ? w.freqRank : 99999;
      score += Math.min(40, Math.floor(rank / 400));
      scored.push(score);
      candidates.push(w);
    }
    const order: number[] = [];
    for (let i: number = 0; i < candidates.length; i++) {
      order.push(i);
    }
    order.sort((a: number, b: number) => scored[a] - scored[b]);
    const out: AssocCandidate[] = [];
    for (const idx of order) {
      const item: AssocCandidate = fromWord(candidates[idx]);
      if (!LocalWordAssoc.containsWord(out, item.word)) {
        out.push(item);
      }
      if (out.length >= 8) {
        break;
      }
    }
    return out;
  }

  private static computeRelated(dict: DictStore, word: WordEntry, exclude: AssocCandidate[]): AssocCandidate[] {
    const out: AssocCandidate[] = [];
    // 1) 词根同根词优先
    if (word.rootId > 0) {
      for (const m of dict.rootMembers(word.rootId, false)) {
        if (m.id !== word.id && !LocalWordAssoc.containsWord(out, m.spelling)) {
          out.push(fromWord(m));
        }
        if (out.length >= 4) {
          break;
        }
      }
    }
    // 2) 同词族：共享至少 4 个字符词干（短词放宽到 3）
    const target: string = word.spelling.toLowerCase();
    const stemLen: number = Math.min(4, target.length >= 3 ? 3 : target.length);
    if (stemLen >= 3) {
      const family: WordEntry[] = [];
      for (const w of dict.allWords()) {
        if (w.id === word.id) {
          continue;
        }
        const s: string = w.spelling.toLowerCase();
        if (Math.abs(s.length - target.length) > 8) {
          continue;
        }
        const cp: number = commonPrefix(target, s);
        if (cp >= stemLen && (cp === target.length || cp === s.length || cp >= 4)) {
          if (!LocalWordAssoc.containsWord(out, s) && !LocalWordAssoc.containsCandidate(exclude, s)) {
            family.push(w);
          }
        }
      }
      family.sort((a: WordEntry, b: WordEntry) => {
        const da: number = Math.abs(a.spelling.length - target.length);
        const db: number = Math.abs(b.spelling.length - target.length);
        return da - db;
      });
      for (const w of family) {
        if (out.length >= 8) {
          break;
        }
        if (!LocalWordAssoc.containsWord(out, w.spelling)) {
          out.push(fromWord(w));
        }
      }
    }
    return out;
  }

  private static computeCategory(dict: DictStore, word: WordEntry, exclude: AssocCandidate[]): AssocCandidate[] {
    const keywords: string[] = meaningKeywords(word.meaningZh, word.pos);
    if (keywords.length === 0) {
      return [];
    }
    const scoredWord: string[] = [];
    const scores: number[] = [];
    for (const w of dict.allWords()) {
      if (w.id === word.id) {
        continue;
      }
      if (word.pos.length > 0 && w.pos.length > 0 && word.pos !== w.pos) {
        continue;
      }
      let hit: number = 0;
      for (const k of keywords) {
        if (w.meaningZh.includes(k)) {
          hit++;
        }
      }
      if (hit === 0) {
        continue;
      }
      scoredWord.push(w.spelling);
      scores.push(hit * 10 + (w.pos === word.pos ? 3 : 0));
    }
    const order: number[] = [];
    for (let i: number = 0; i < scoredWord.length; i++) {
      order.push(i);
    }
    order.sort((a: number, b: number) => scores[b] - scores[a]);
    const out: AssocCandidate[] = [];
    for (const idx of order) {
      const spelling: string = scoredWord[idx];
      if (LocalWordAssoc.containsWord(out, spelling) || LocalWordAssoc.containsCandidate(exclude, spelling)) {
        continue;
      }
      const hit: WordEntry | null = dict.lookup(spelling);
      if (hit !== null) {
        out.push(fromWord(hit));
      }
      if (out.length >= 8) {
        break;
      }
    }
    return out;
  }

  private static computeScene(dict: DictStore, word: WordEntry, exclude: AssocCandidate[]): AssocCandidate[] {
    const out: AssocCandidate[] = [];
    const example: string = word.example !== undefined ? word.example : '';
    if (example.length > 0) {
      const parts: string[] = example.split(/\s+/);
      for (const part of parts) {
        const token: string = cleanToken(part);
        if (token.length < 2 || token === word.spelling.toLowerCase() || STOP_WORDS.has(token)) {
          continue;
        }
        if (LocalWordAssoc.containsWord(out, token) || LocalWordAssoc.containsCandidate(exclude, token)) {
          continue;
        }
        const hit: WordEntry | null = dict.lookup(token);
        if (hit !== null && hit.id !== word.id) {
          out.push(fromWord(hit));
        }
        if (out.length >= 8) {
          break;
        }
      }
    }
    // 例句不足时用同类词补位，保证场景层也有可点的内容
    if (out.length < 4) {
      for (const c of exclude) {
        if (out.length >= 6) {
          break;
        }
        if (!LocalWordAssoc.containsWord(out, c.word)) {
          out.push(c);
        }
      }
    }
    return out;
  }

  private static containsWord(list: AssocCandidate[], word: string): boolean {
    const key: string = word.toLowerCase();
    for (const item of list) {
      if (item.word.toLowerCase() === key) {
        return true;
      }
    }
    return false;
  }

  private static containsCandidate(list: AssocCandidate[], word: string): boolean {
    return LocalWordAssoc.containsWord(list, word);
  }
}

/** 把 AI 返回的一层转成可点击的联想词；本地词库未收录的保留 AI 释义并标记 exists=false */
export function mapAiLayer(items: WordAssocItem[], dict: DictStore, targetWord: string,
                           fallback: AssocCandidate[]): AssocCandidate[] {
  if (items === undefined || items === null || items.length === 0) {
    return fallback;
  }
  const out: AssocCandidate[] = [];
  const seen: Set<string> = new Set<string>();
  const target: string = targetWord.toLowerCase();
  for (const item of items) {
    const raw: string = item !== undefined && item !== null && item.word !== undefined ? shortWord(item.word) : '';
    if (raw.length === 0) {
      continue;
    }
    const key: string = raw.toLowerCase();
    if (key === target || seen.has(key)) {
      continue;
    }
    seen.add(key);
    const hit: WordEntry | null = dict.lookup(raw);
    const gloss: string = item.gloss !== undefined && item.gloss !== null ? item.gloss : '';
    if (hit !== null) {
      const c: AssocCandidate = fromWord(hit);
      c.gloss = gloss;
      c.source = 'ai';
      out.push(c);
    } else {
      out.push({
        word: raw.toLowerCase(),
        wordId: 0,
        meaningZh: gloss,
        phoneticUk: '',
        gloss: gloss,
        source: 'ai',
        exists: false
      });
    }
  }
  return out.length > 0 ? out : fallback;
}

export function mergeAiLayers(ai: WordAssocApiResult, dict: DictStore, targetWord: string,
                              local: WordAssocLayers): WordAssocLayers {
  return {
    similar: mapAiLayer(ai.similar, dict, targetWord, local.similar),
    related: mapAiLayer(ai.related, dict, targetWord, local.related),
    category: mapAiLayer(ai.category, dict, targetWord, local.category),
    scene: mapAiLayer(ai.scene, dict, targetWord, local.scene)
  };
}

export function emptyWordAssocLayers(): WordAssocLayers {
  return emptyLayers();
}
