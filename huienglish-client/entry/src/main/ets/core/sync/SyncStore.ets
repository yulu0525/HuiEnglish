import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DbHelper } from '../db/DbHelper';
import { QuizStore } from '../quiz/QuizStore';
import {
  ApiClient,
  SyncChangeItem,
  SyncPullResult,
  SyncPushItem,
  SyncPushResponse,
  SyncPushResult
} from '../http/ApiClient';

export interface SyncSummary {
  pushed: number;
  pulled: number;
  error: string;
  loggedIn: boolean;
}

const TABLE_VOCAB: string = 'hx_vocab';
const TABLE_REVIEW: string = 'hx_review_log';
const TABLE_DAILY: string = 'hx_daily_stat';
const PUSH_BATCH: number = 200;
const PULL_LIMIT: number = 200;
const MAX_PUSH_ROUNDS: number = 20;
const MAX_PULL_ROUNDS: number = 20;
const AUTO_SYNC_INTERVAL_MS: number = 15000;

interface VocabSyncData {
  wordId: number;
  clientUuid: string;
  learnStatus: string;
  easeFactor: number;
  intervalDays: number;
  dueAt: number;
  reviewCount: number;
  lapseCount: number;
  masteredAt: number | null;
  addedAt: number;
  sourceChannel: string;
  contextSentence: string | null;
  note: string;
  updatedAt: number;
  deletedAt: number | null;
}

interface ReviewSyncData {
  wordId: number;
  clientUuid: string;
  reviewGrade: number;
  reviewMode: string;
  durationMs: number;
  reviewedAt: number;
}

interface DailySyncData {
  statDate: string;
  newWordCount: number;
  reviewWordCount: number;
  correctWordCount: number;
  durationSeconds: number;
  wordClickCount: number;
  aiExampleCount: number;
  aiArticleCount: number;
  translateCount: number;
  tipReadCount: number;
  practiceCount: number;
  practiceCorrectCount: number;
  updatedAt: number;
}

interface VocabPullData {
  wordId?: number;
  clientUuid?: string;
  learnStatus?: string;
  easeFactor?: number;
  intervalDays?: number;
  dueAt?: number | null;
  reviewCount?: number;
  lapseCount?: number;
  masteredAt?: number | null;
  addedAt?: number | null;
  sourceChannel?: string;
  contextSentence?: string | null;
  note?: string;
  updatedAt?: number | null;
  deletedAt?: number | null;
}

interface ReviewPullData {
  wordId?: number;
  clientUuid?: string;
  reviewGrade?: number;
  reviewMode?: string;
  durationMs?: number;
  reviewedAt?: number | null;
  createdAt?: number | null;
}

interface DailyPullData {
  statDate?: string;
  newWordCount?: number;
  reviewWordCount?: number;
  correctWordCount?: number;
  durationSeconds?: number;
  wordClickCount?: number;
  aiExampleCount?: number;
  aiArticleCount?: number;
  translateCount?: number;
  tipReadCount?: number;
  practiceCount?: number;
  practiceCorrectCount?: number;
  updatedAt?: number | null;
}

interface CleanMark {
  table: string;
  key: string;
}

/**
 * 本地学习数据与云端同步：
 * 1) push：把带 dirty 标记的生词 / 日报和未上传的复习流水分批（≤200）推到 /api/v1/sync/push；
 * 2) pull：按游标增量拉取服务端变更并按 wordId / clientUuid / statDate 合并回本地；
 * 3) 登录后首页显示、加入生词/复习后以及报表页刷新时触发，云端报表因此能统计到生词本与学习时长。
 */
export class SyncStore {
  private static running: Promise<SyncSummary> | null = null;
  private static lastSyncAt: number = 0;

  static async syncNow(ctx: common.Context): Promise<SyncSummary> {
    if (!ApiClient.isLoggedIn()) {
      return { pushed: 0, pulled: 0, error: '未登录', loggedIn: false };
    }
    if (SyncStore.running !== null) {
      return SyncStore.running;
    }
    const task: Promise<SyncSummary> = SyncStore.doSync(ctx);
    SyncStore.running = task;
    try {
      return await task;
    } finally {
      SyncStore.running = null;
      SyncStore.lastSyncAt = Date.now();
    }
  }

  /** 页面进入或学习行为后的静默同步：15 秒内不重复，失败不打断用户操作 */
  static async syncSoon(ctx: common.Context): Promise<void> {
    if (!ApiClient.isLoggedIn() || SyncStore.running !== null) {
      return;
    }
    if (Date.now() - SyncStore.lastSyncAt < AUTO_SYNC_INTERVAL_MS) {
      return;
    }
    try {
      const summary: SyncSummary = await SyncStore.syncNow(ctx);
      if (summary.error.length > 0) {
        console.warn(`syncSoon failed: ${summary.error}`);
      }
    } catch (e) {
      console.warn(`syncSoon failed: ${JSON.stringify(e)}`);
    }
  }

  static lastSyncTime(): number {
    return SyncStore.lastSyncAt;
  }

  private static async doSync(ctx: common.Context): Promise<SyncSummary> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    let pushed: number = 0;
    let pulled: number = 0;
    try {
      // 1) 推送本地待同步数据
      let hasInvalid: boolean = false;
      for (let round = 0; round < MAX_PUSH_ROUNDS && !hasInvalid; round++) {
        const batch: SyncPushItem[] = [];
        const marks: CleanMark[] = [];
        await SyncStore.collectBatch(store, batch, marks);
        if (batch.length === 0) {
          break;
        }
        const resp: SyncPushResponse = await ApiClient.syncPush(batch);
        let cleaned: number = 0;
        hasInvalid = await SyncStore.applyPushResults(store, resp, marks, (count: number): void => {
          cleaned = count;
        });
        pushed += cleaned;
        if (cleaned === 0 || batch.length < PUSH_BATCH) {
          break;
        }
      }

      // 2) 拉取云端增量并合并到本地
      let cursor: string = await SyncStore.getMeta(store, 'pull_cursor');
      for (let round = 0; round < MAX_PULL_ROUNDS; round++) {
        const res: SyncPullResult = await ApiClient.syncPull(cursor, PULL_LIMIT);
        if (res.changes !== undefined && res.changes !== null) {
          for (const change of res.changes) {
            await SyncStore.applyChange(store, change);
            pulled++;
          }
        }
        if (res.cursor !== undefined && res.cursor !== null && res.cursor.length > 0) {
          cursor = res.cursor;
        }
        if (!res.hasMore || res.changes.length === 0) {
          break;
        }
      }
      await SyncStore.setMeta(store, 'pull_cursor', cursor);
      await SyncStore.setMeta(store, 'last_sync_at', `${Date.now()}`);
      // 顺带上传本地尚未同步的单词测评记录（幂等，失败保留待下次重试）
      pushed += await QuizStore.pushPending(ctx);
      return { pushed: pushed, pulled: pulled, error: '', loggedIn: true };
    } catch (e) {
      const msg: string = e instanceof Error ? e.message : JSON.stringify(e);
      return { pushed: pushed, pulled: pulled, error: msg, loggedIn: true };
    }
  }

  // ------------------------------------------------------------------ 推送

  private static async collectBatch(store: relationalStore.RdbStore, batch: SyncPushItem[],
    marks: CleanMark[]): Promise<void> {
    // 生词本
    if (batch.length < PUSH_BATCH) {
      const remain: number = PUSH_BATCH - batch.length;
      const rs: relationalStore.ResultSet = await store.querySql(
        'SELECT * FROM hx_vocab WHERE COALESCE(dirty, 0) = 1 ORDER BY updated_at ASC LIMIT ?', [remain]);
      while (batch.length < PUSH_BATCH && rs.goToNextRow()) {
        const wordId: number = rs.getLong(rs.getColumnIndex('word_id'));
        const data: VocabSyncData = {
          wordId: wordId,
          clientUuid: rs.getString(rs.getColumnIndex('client_uuid')),
          learnStatus: rs.getString(rs.getColumnIndex('learn_status')),
          easeFactor: rs.getDouble(rs.getColumnIndex('ease_factor')),
          intervalDays: rs.getLong(rs.getColumnIndex('interval_days')),
          dueAt: rs.getLong(rs.getColumnIndex('due_at')),
          reviewCount: rs.getLong(rs.getColumnIndex('review_count')),
          lapseCount: rs.getLong(rs.getColumnIndex('lapse_count')),
          masteredAt: SyncStore.nullableLong(rs, 'mastered_at'),
          addedAt: rs.getLong(rs.getColumnIndex('added_at')),
          sourceChannel: rs.getString(rs.getColumnIndex('source_channel')),
          contextSentence: SyncStore.nullableStr(rs, 'context_sentence'),
          note: rs.getString(rs.getColumnIndex('note')),
          updatedAt: rs.getLong(rs.getColumnIndex('updated_at')),
          deletedAt: SyncStore.nullableLong(rs, 'deleted_at')
        };
        batch.push({ table: TABLE_VOCAB, op: 'upsert', data: data });
        marks.push({ table: TABLE_VOCAB, key: `${wordId}` });
      }
      rs.close();
    }

    // 每日统计（含学习时长 / 点词查词 / AI 行为计数）
    if (batch.length < PUSH_BATCH) {
      const remain: number = PUSH_BATCH - batch.length;
      const rs: relationalStore.ResultSet = await store.querySql(
        'SELECT * FROM hx_daily_stat WHERE COALESCE(dirty, 0) = 1 ORDER BY stat_date ASC LIMIT ?', [remain]);
      while (batch.length < PUSH_BATCH && rs.goToNextRow()) {
        const statDate: string = rs.getString(rs.getColumnIndex('stat_date'));
        const data: DailySyncData = {
          statDate: statDate,
          newWordCount: rs.getLong(rs.getColumnIndex('new_word_count')),
          reviewWordCount: rs.getLong(rs.getColumnIndex('review_word_count')),
          correctWordCount: rs.getLong(rs.getColumnIndex('correct_word_count')),
          durationSeconds: rs.getLong(rs.getColumnIndex('duration_seconds')),
          wordClickCount: rs.getLong(rs.getColumnIndex('word_click_count')),
          aiExampleCount: rs.getLong(rs.getColumnIndex('ai_example_count')),
          aiArticleCount: rs.getLong(rs.getColumnIndex('ai_article_count')),
          translateCount: rs.getLong(rs.getColumnIndex('translate_count')),
          tipReadCount: rs.getLong(rs.getColumnIndex('tip_read_count')),
          practiceCount: rs.getLong(rs.getColumnIndex('practice_count')),
          practiceCorrectCount: rs.getLong(rs.getColumnIndex('practice_correct_count')),
          updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
        };
        batch.push({ table: TABLE_DAILY, op: 'upsert', data: data });
        marks.push({ table: TABLE_DAILY, key: statDate });
      }
      rs.close();
    }

    // 复习流水（只追加）
    if (batch.length < PUSH_BATCH) {
      const remain: number = PUSH_BATCH - batch.length;
      const rs: relationalStore.ResultSet = await store.querySql(
        'SELECT * FROM hx_review_log WHERE synced = 0 ORDER BY reviewed_at ASC LIMIT ?', [remain]);
      while (batch.length < PUSH_BATCH && rs.goToNextRow()) {
        const clientUuid: string = rs.getString(rs.getColumnIndex('client_uuid'));
        const data: ReviewSyncData = {
          wordId: rs.getLong(rs.getColumnIndex('word_id')),
          clientUuid: clientUuid,
          reviewGrade: rs.getLong(rs.getColumnIndex('review_grade')),
          reviewMode: rs.getString(rs.getColumnIndex('review_mode')),
          durationMs: rs.getLong(rs.getColumnIndex('duration_ms')),
          reviewedAt: rs.getLong(rs.getColumnIndex('reviewed_at'))
        };
        batch.push({ table: TABLE_REVIEW, op: 'append', data: data });
        marks.push({ table: TABLE_REVIEW, key: clientUuid });
      }
      rs.close();
    }
  }

  private static async applyPushResults(store: relationalStore.RdbStore, resp: SyncPushResponse,
    marks: CleanMark[], onCleaned: (count: number) => void): Promise<boolean> {
    let hasInvalid: boolean = false;
    let cleaned: number = 0;
    const results: SyncPushResult[] = resp.results === undefined || resp.results === null ? [] : resp.results;
    for (const result of results) {
      if (result.index < 0 || result.index >= marks.length) {
        continue;
      }
      const mark: CleanMark = marks[result.index];
      if (result.status === 'applied' || result.status === 'duplicate' || result.status === 'conflict') {
        await SyncStore.markClean(store, mark);
        cleaned++;
      } else {
        console.warn(`sync push item rejected table=${mark.table} status=${result.status} message=${result.message}`);
        hasInvalid = true;
      }
    }
    onCleaned(cleaned);
    return hasInvalid;
  }

  private static async markClean(store: relationalStore.RdbStore, mark: CleanMark): Promise<void> {
    if (mark.table === TABLE_VOCAB) {
      await store.executeSql('UPDATE hx_vocab SET dirty = 0 WHERE word_id = ?', [Number(mark.key)]);
    } else if (mark.table === TABLE_DAILY) {
      await store.executeSql('UPDATE hx_daily_stat SET dirty = 0 WHERE stat_date = ?', [mark.key]);
    } else if (mark.table === TABLE_REVIEW) {
      await store.executeSql('UPDATE hx_review_log SET synced = 1 WHERE client_uuid = ?', [mark.key]);
    }
  }

  // ------------------------------------------------------------------ 拉取合并

  private static async applyChange(store: relationalStore.RdbStore, change: SyncChangeItem): Promise<void> {
    if (change === null || change.data === null || change.data === undefined) {
      return;
    }
    if (change.table === TABLE_VOCAB) {
      await SyncStore.mergeVocab(store, change.data as VocabPullData);
    } else if (change.table === TABLE_REVIEW) {
      await SyncStore.mergeReview(store, change.data as ReviewPullData);
    } else if (change.table === TABLE_DAILY) {
      await SyncStore.mergeDaily(store, change.data as DailyPullData);
    }
  }

  private static async mergeVocab(store: relationalStore.RdbStore, data: VocabPullData): Promise<void> {
    const wordId: number = SyncStore.num(data.wordId, 0);
    if (wordId <= 0) {
      return;
    }
    const incomingUpdated: number = SyncStore.num(data.updatedAt, Date.now());
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT id, updated_at, COALESCE(dirty, 0) AS dirty FROM hx_vocab WHERE word_id = ?', [wordId]);
    let localId: number = 0;
    let localUpdated: number = 0;
    let localDirty: number = 0;
    if (rs.goToNextRow()) {
      localId = rs.getLong(rs.getColumnIndex('id'));
      localUpdated = rs.getLong(rs.getColumnIndex('updated_at'));
      localDirty = rs.getLong(rs.getColumnIndex('dirty'));
    }
    rs.close();
    if (localId > 0 && localDirty === 1 && localUpdated > incomingUpdated) {
      // 本地还有更新的未上传修改，保留本地版本
      return;
    }
    const params: Array<relationalStore.ValueType> = [
      SyncStore.strVal(data.clientUuid, ''),
      SyncStore.strVal(data.learnStatus, 'learning'),
      SyncStore.num(data.easeFactor, 2.5),
      SyncStore.num(data.intervalDays, 0),
      SyncStore.num(data.dueAt, 0),
      SyncStore.num(data.reviewCount, 0),
      SyncStore.num(data.lapseCount, 0),
      SyncStore.nullableNum(data.masteredAt),
      SyncStore.num(data.addedAt, incomingUpdated),
      SyncStore.strVal(data.sourceChannel, 'manual'),
      SyncStore.nullableStrVal(data.contextSentence),
      SyncStore.strVal(data.note, ''),
      SyncStore.nullableNum(data.deletedAt),
      incomingUpdated
    ];
    if (localId > 0) {
      params.push(localId);
      await store.executeSql(
        `UPDATE hx_vocab SET client_uuid = ?, learn_status = ?, ease_factor = ?, interval_days = ?, due_at = ?,
          review_count = ?, lapse_count = ?, mastered_at = ?, added_at = ?, source_channel = ?, context_sentence = ?,
          note = ?, deleted_at = ?, updated_at = ?, dirty = 0 WHERE id = ?`, params);
    } else {
      params.push(wordId);
      await store.executeSql(
        `INSERT INTO hx_vocab (client_uuid, learn_status, ease_factor, interval_days, due_at,
          review_count, lapse_count, mastered_at, added_at, source_channel, context_sentence,
          note, deleted_at, updated_at, dirty, word_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)`, params);
    }
  }

  private static async mergeReview(store: relationalStore.RdbStore, data: ReviewPullData): Promise<void> {
    const clientUuid: string = SyncStore.strVal(data.clientUuid, '');
    if (clientUuid.length === 0) {
      return;
    }
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT id FROM hx_review_log WHERE client_uuid = ?', [clientUuid]);
    let exists: boolean = false;
    if (rs.goToNextRow()) {
      exists = true;
    }
    rs.close();
    if (exists) {
      await store.executeSql('UPDATE hx_review_log SET synced = 1 WHERE client_uuid = ?', [clientUuid]);
      return;
    }
    await store.executeSql(
      `INSERT INTO hx_review_log (word_id, client_uuid, review_grade, review_mode, duration_ms, reviewed_at, synced)
       VALUES (?, ?, ?, ?, ?, ?, 1)`,
      [SyncStore.num(data.wordId, 0), clientUuid, SyncStore.num(data.reviewGrade, 0),
        SyncStore.strVal(data.reviewMode, 'flashcard'), SyncStore.num(data.durationMs, 0),
        SyncStore.num(data.reviewedAt, SyncStore.num(data.createdAt, Date.now()))]);
  }

  private static async mergeDaily(store: relationalStore.RdbStore, data: DailyPullData): Promise<void> {
    const statDate: string = SyncStore.strVal(data.statDate, '');
    if (statDate.length === 0) {
      return;
    }
    const incomingUpdated: number = SyncStore.num(data.updatedAt, Date.now());
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM hx_daily_stat WHERE stat_date = ?', [statDate]);
    let exists: boolean = false;
    let localDirty: number = 0;
    let localUpdated: number = 0;
    let lNew: number = 0;
    let lReview: number = 0;
    let lCorrect: number = 0;
    let lDuration: number = 0;
    let lClicks: number = 0;
    let lExamples: number = 0;
    let lArticles: number = 0;
    let lTranslate: number = 0;
    let lTipRead: number = 0;
    let lPractice: number = 0;
    let lPracticeCorrect: number = 0;
    if (rs.goToNextRow()) {
      exists = true;
      localDirty = rs.getLong(rs.getColumnIndex('dirty'));
      localUpdated = rs.getLong(rs.getColumnIndex('updated_at'));
      lNew = rs.getLong(rs.getColumnIndex('new_word_count'));
      lReview = rs.getLong(rs.getColumnIndex('review_word_count'));
      lCorrect = rs.getLong(rs.getColumnIndex('correct_word_count'));
      lDuration = rs.getLong(rs.getColumnIndex('duration_seconds'));
      lClicks = rs.getLong(rs.getColumnIndex('word_click_count'));
      lExamples = rs.getLong(rs.getColumnIndex('ai_example_count'));
      lArticles = rs.getLong(rs.getColumnIndex('ai_article_count'));
      lTranslate = rs.getLong(rs.getColumnIndex('translate_count'));
      lTipRead = rs.getLong(rs.getColumnIndex('tip_read_count'));
      lPractice = rs.getLong(rs.getColumnIndex('practice_count'));
      lPracticeCorrect = rs.getLong(rs.getColumnIndex('practice_correct_count'));
    }
    rs.close();
    if (exists && localDirty === 1 && localUpdated > incomingUpdated) {
      return;
    }
    const newCnt: number = Math.max(lNew, SyncStore.num(data.newWordCount, 0));
    const reviewCnt: number = Math.max(lReview, SyncStore.num(data.reviewWordCount, 0));
    const correctCnt: number = Math.max(lCorrect, SyncStore.num(data.correctWordCount, 0));
    const duration: number = Math.max(lDuration, SyncStore.num(data.durationSeconds, 0));
    const clicks: number = Math.max(lClicks, SyncStore.num(data.wordClickCount, 0));
    const examples: number = Math.max(lExamples, SyncStore.num(data.aiExampleCount, 0));
    const articles: number = Math.max(lArticles, SyncStore.num(data.aiArticleCount, 0));
    const translates: number = Math.max(lTranslate, SyncStore.num(data.translateCount, 0));
    const tipReads: number = Math.max(lTipRead, SyncStore.num(data.tipReadCount, 0));
    const practices: number = Math.max(lPractice, SyncStore.num(data.practiceCount, 0));
    const practiceCorrects: number = Math.max(lPracticeCorrect, SyncStore.num(data.practiceCorrectCount, 0));
    const updatedAt: number = Math.max(localUpdated, incomingUpdated);
    if (exists) {
      await store.executeSql(
        `UPDATE hx_daily_stat SET new_word_count = ?, review_word_count = ?, correct_word_count = ?,
          duration_seconds = ?, word_click_count = ?, ai_example_count = ?, ai_article_count = ?,
          translate_count = ?, tip_read_count = ?, practice_count = ?, practice_correct_count = ?,
          updated_at = ?, dirty = 0 WHERE stat_date = ?`,
        [newCnt, reviewCnt, correctCnt, duration, clicks, examples, articles, translates,
          tipReads, practices, practiceCorrects, updatedAt, statDate]);
    } else {
      await store.executeSql(
        `INSERT INTO hx_daily_stat (stat_date, new_word_count, review_word_count, correct_word_count,
          duration_seconds, word_click_count, ai_example_count, ai_article_count, translate_count,
          tip_read_count, practice_count, practice_correct_count, updated_at, dirty)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
        [statDate, newCnt, reviewCnt, correctCnt, duration, clicks, examples, articles, translates,
          tipReads, practices, practiceCorrects, updatedAt]);
    }
  }

  // ------------------------------------------------------------------ 工具

  private static async getMeta(store: relationalStore.RdbStore, key: string): Promise<string> {
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT value FROM hx_sync_meta WHERE key = ?', [key]);
    let value: string = '';
    if (rs.goToNextRow()) {
      value = rs.getString(rs.getColumnIndex('value'));
    }
    rs.close();
    return value;
  }

  private static async setMeta(store: relationalStore.RdbStore, key: string, value: string): Promise<void> {
    await store.executeSql('INSERT OR REPLACE INTO hx_sync_meta (key, value) VALUES (?, ?)', [key, value]);
  }

  private static nullableLong(rs: relationalStore.ResultSet, column: string): number | null {
    const idx: number = rs.getColumnIndex(column);
    if (idx < 0 || rs.isColumnNull(idx)) {
      return null;
    }
    return rs.getLong(idx);
  }

  private static nullableStr(rs: relationalStore.ResultSet, column: string): string | null {
    const idx: number = rs.getColumnIndex(column);
    if (idx < 0 || rs.isColumnNull(idx)) {
      return null;
    }
    return rs.getString(idx);
  }

  private static num(v: number | null | undefined, fallback: number): number {
    return v === undefined || v === null ? fallback : v;
  }

  private static strVal(v: string | null | undefined, fallback: string): string {
    return v === undefined || v === null ? fallback : v;
  }

  private static nullableNum(v: number | null | undefined): number | null {
    return v === undefined || v === null ? null : v;
  }

  private static nullableStrVal(v: string | null | undefined): string | null {
    return v === undefined || v === null ? null : v;
  }
}
