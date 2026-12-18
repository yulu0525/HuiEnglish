export interface WordEntry {
  id: number;
  spelling: string;
  lemma: string;
  phoneticUk: string;
  phoneticUs: string;
  pos: string;
  meaningZh: string;
  cefr: string;
  freqRank: number;
  rootId: number;
  syllables: string;
  stress: number;
  example: string;
  exampleZh: string;
  /** 四六级词库标记：cet4 / cet6 / cet4,cet6；通用词库不带此字段 */
  examTag?: string;
  /** 例句来源：tatoeba / ted2013（仅 CC-BY-NC-ND 补漏例句标记） */
  exampleSource?: string;
  /** 词根词缀助记（engra 词根库，已清洗的逐词助记） */
  mnemonic?: string;
}

export interface RootEntry {
  id: number;
  rootType: string;
  rootText: string;
  meaningZh: string;
  originZh: string;
  storyZh: string;
  /** 归属该词根的单词 id 列表（含演示词与四六级词） */
  rootWordIds?: number[];
}

export interface VocabRow {
  id: number;
  wordId: number;
  clientUuid: string;
  learnStatus: string;
  easeFactor: number;
  intervalDays: number;
  dueAt: number;
  reviewCount: number;
  lapseCount: number;
  addedAt: number;
  sourceChannel: string;
  contextSentence: string;
  updatedAt: number;
}

export interface VocabView {
  row: VocabRow;
  word: WordEntry | null;
}

export interface Sm2Result {
  easeFactor: number;
  intervalDays: number;
  reviewCount: number;
  lapseCount: number;
  learnStatus: string;
  dueAt: number;
}

export interface VocabStats {
  total: number;
  learning: number;
  mastered: number;
  dueToday: number;
}

export interface DailyStatRow {
  statDate: string;
  newWordCount: number;
  reviewWordCount: number;
  correctWordCount: number;
  durationSeconds: number;
  /** 点击查词次数（阅读器/单词详情例句点词） */
  wordClickCount: number;
  /** AI 生成例句条数（新生成） */
  aiExampleCount: number;
  /** AI 生成文章篇数 */
  aiArticleCount: number;
  /** 全文翻译次数（新生成） */
  translateCount: number;
  /** 阅读英语使用技巧条数 */
  tipReadCount: number;
  /** AI 造句批改次数 */
  practiceCount: number;
  /** AI 造句批改达标次数（score >= 3） */
  practiceCorrectCount: number;
}

export interface LoginResult {
  accessToken: string;
  refreshToken: string;
  tokenType: string;
  expiresIn: number;
  user: UserView;
}

export interface UserView {
  id: number;
  phone: string;
  nickname: string;
  avatarUrl: string;
  learnGoal: string;
  cefrLevel: string;
  newUser: boolean;
}

export interface QuotaView {
  planCode: string;
  dailyArticleQuota: number;
  dailyArticleUsed: number;
  dailySpeechQuota: number;
  dailySpeechUsed: number;
  monthlyTokenQuota: number;
  monthlyTokenUsed: number;
  quotaDate: string;
  quotaMonth: string;
  resetAt: string;
}

export interface MeResult {
  user: UserView;
  quota: QuotaView;
}

export interface AiStreamDelta {
  text: string;
}

export interface AiStreamDone {
  promptTokens: number;
  completionTokens: number;
  durationMs: number;
  providerId: number;
  model: string;
  chars: number;
}

export interface AiStreamError {
  code: number;
  message: string;
  data: Object | null;
}
