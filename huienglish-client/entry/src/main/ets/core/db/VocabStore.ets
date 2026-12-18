import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { DbHelper } from '../db/DbHelper';
import { DictStore } from '../dict/DictStore';
import { sm2Next, Sm2Next } from '../review/Sm2';
import { DailyStatRow, Sm2Result, VocabRow, VocabStats, VocabView } from '../model/Types';

function todayKey(): string {
  const d: Date = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function dateKey(offsetDays: number): string {
  const d: Date = new Date(Date.now() + offsetDays * 86400000);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

export class VocabStore {

  private static readRow(rs: relationalStore.ResultSet): VocabRow {
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      wordId: rs.getLong(rs.getColumnIndex('word_id')),
      clientUuid: rs.getString(rs.getColumnIndex('client_uuid')),
      learnStatus: rs.getString(rs.getColumnIndex('learn_status')),
      easeFactor: rs.getDouble(rs.getColumnIndex('ease_factor')),
      intervalDays: rs.getLong(rs.getColumnIndex('interval_days')),
      dueAt: rs.getLong(rs.getColumnIndex('due_at')),
      reviewCount: rs.getLong(rs.getColumnIndex('review_count')),
      lapseCount: rs.getLong(rs.getColumnIndex('lapse_count')),
      addedAt: rs.getLong(rs.getColumnIndex('added_at')),
      sourceChannel: rs.getString(rs.getColumnIndex('source_channel')),
      contextSentence: rs.getString(rs.getColumnIndex('context_sentence')),
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
    };
  }

  /** 加入生词本；已存在则只更新原句上下文 */
  static async addWord(ctx: common.Context, wordId: number, sourceChannel: string,
    contextSentence: string): Promise<boolean> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const now: number = Date.now();
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT id, context_sentence FROM hx_vocab WHERE word_id = ? AND deleted_at IS NULL', [wordId]);
    let exists: boolean = false;
    if (rs.goToNextRow()) {
      exists = true;
      const oldContext: string = rs.getString(rs.getColumnIndex('context_sentence'));
      rs.close();
      if (contextSentence.length > 0 && (oldContext === null || oldContext.length === 0)) {
        await store.executeSql('UPDATE hx_vocab SET context_sentence = ?, updated_at = ?, dirty = 1 WHERE word_id = ?',
          [contextSentence, now, wordId]);
      }
    } else {
      rs.close();
    }
    if (exists) {
      return false;
    }
    const uuid: string = util.generateRandomUUID(true);
    await store.executeSql(
      `INSERT INTO hx_vocab (word_id, client_uuid, learn_status, ease_factor, interval_days, due_at,
        review_count, lapse_count, added_at, source_channel, context_sentence, updated_at, dirty)
       VALUES (?, ?, 'learning', 2.5, 0, ?, 0, 0, ?, ?, ?, ?, 1)`,
      [wordId, uuid, now, now, sourceChannel, contextSentence, now]);
    await VocabStore.bumpDaily(ctx, 'new_word_count', false);
    return true;
  }

  static async listVocab(ctx: common.Context): Promise<VocabView[]> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM hx_vocab WHERE deleted_at IS NULL ORDER BY added_at DESC LIMIT 500', []);
    const out: VocabView[] = [];
    const dict: DictStore = DictStore.get();
    while (rs.goToNextRow()) {
      const row: VocabRow = VocabStore.readRow(rs);
      out.push({ row: row, word: dict.getById(row.wordId) });
    }
    rs.close();
    return out;
  }

  static async listDue(ctx: common.Context): Promise<VocabView[]> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const now: number = Date.now();
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM hx_vocab WHERE deleted_at IS NULL AND due_at <= ? ORDER BY due_at ASC LIMIT 100', [now]);
    const out: VocabView[] = [];
    const dict: DictStore = DictStore.get();
    while (rs.goToNextRow()) {
      const row: VocabRow = VocabStore.readRow(rs);
      out.push({ row: row, word: dict.getById(row.wordId) });
    }
    rs.close();
    return out;
  }

  /** 提交一次复习评分：更新 SM-2 状态、写复习流水、写日统计 */
  static async grade(ctx: common.Context, vocabId: number, grade: number): Promise<Sm2Result> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM hx_vocab WHERE id = ?', [vocabId]);
    let row: VocabRow | null = null;
    if (rs.goToNextRow()) {
      row = VocabStore.readRow(rs);
    }
    rs.close();
    const now: number = Date.now();
    if (row === null) {
      return {
        easeFactor: 2.5, intervalDays: 0, reviewCount: 0, lapseCount: 0,
        learnStatus: 'learning', dueAt: now
      };
    }
    const next: Sm2Next = sm2Next(row.easeFactor, row.intervalDays, row.reviewCount, row.lapseCount, grade);
    await store.executeSql(
      `UPDATE hx_vocab SET learn_status = ?, ease_factor = ?, interval_days = ?, due_at = ?,
        review_count = ?, lapse_count = ?, updated_at = ?, dirty = 1 WHERE id = ?`,
      [next.learnStatus, next.easeFactor, next.intervalDays, next.dueAt,
        next.reviewCount, next.lapseCount, now, vocabId]);
    const reviewUuid: string = util.generateRandomUUID(true);
    await store.executeSql(
      `INSERT INTO hx_review_log (word_id, client_uuid, review_grade, review_mode, duration_ms, reviewed_at, synced)
       VALUES (?, ?, ?, 'flashcard', ?, ?, 0)`,
      [row.wordId, reviewUuid, grade, 0, now]);
    await VocabStore.bumpDaily(ctx, 'review_word_count', grade >= 4);
    return {
      easeFactor: next.easeFactor,
      intervalDays: next.intervalDays,
      reviewCount: next.reviewCount,
      lapseCount: next.lapseCount,
      learnStatus: next.learnStatus,
      dueAt: next.dueAt
    };
  }

  private static async bumpDaily(ctx: common.Context, column: string, correct: boolean): Promise<void> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const day: string = todayKey();
    const now: number = Date.now();
    // column 仅由内部常量传入，不存在注入风险
    let sql: string = `INSERT INTO hx_daily_stat (stat_date, ${column}, updated_at, dirty) VALUES (?, 1, ?, 1)
      ON CONFLICT(stat_date) DO UPDATE SET ${column} = ${column} + 1, dirty = 1,
      updated_at = excluded.updated_at`;
    await store.executeSql(sql, [day, now]);
    if (column === 'review_word_count' && correct) {
      sql = `UPDATE hx_daily_stat SET correct_word_count = correct_word_count + 1 WHERE stat_date = ?`;
      await store.executeSql(sql, [day]);
    }
  }

  static async stats(ctx: common.Context): Promise<VocabStats> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const now: number = Date.now();
    let total: number = 0;
    let learning: number = 0;
    let mastered: number = 0;
    let dueToday: number = 0;
    let rs: relationalStore.ResultSet = await store.querySql(
      'SELECT COUNT(*) AS c FROM hx_vocab WHERE deleted_at IS NULL', []);
    if (rs.goToNextRow()) {
      total = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    rs = await store.querySql(
      "SELECT COUNT(*) AS c FROM hx_vocab WHERE deleted_at IS NULL AND learn_status = 'learning'", []);
    if (rs.goToNextRow()) {
      learning = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    rs = await store.querySql(
      "SELECT COUNT(*) AS c FROM hx_vocab WHERE deleted_at IS NULL AND learn_status = 'mastered'", []);
    if (rs.goToNextRow()) {
      mastered = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    rs = await store.querySql(
      'SELECT COUNT(*) AS c FROM hx_vocab WHERE deleted_at IS NULL AND due_at <= ?', [now]);
    if (rs.goToNextRow()) {
      dueToday = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    return { total: total, learning: learning, mastered: mastered, dueToday: dueToday };
  }

  static async dailyRows(ctx: common.Context, days: number): Promise<DailyStatRow[]> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const from: string = dateKey(-(days - 1));
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT * FROM hx_daily_stat WHERE stat_date >= ? ORDER BY stat_date ASC', [from]);
    const out: DailyStatRow[] = [];
    while (rs.goToNextRow()) {
      out.push({
        statDate: rs.getString(rs.getColumnIndex('stat_date')),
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
        practiceCorrectCount: rs.getLong(rs.getColumnIndex('practice_correct_count'))
      });
    }
    rs.close();
    return out;
  }

  static async todayStat(ctx: common.Context): Promise<DailyStatRow> {
    const rows: DailyStatRow[] = await VocabStore.dailyRows(ctx, 1);
    if (rows.length > 0) {
      return rows[0];
    }
    return {
      statDate: todayKey(), newWordCount: 0, reviewWordCount: 0, correctWordCount: 0, durationSeconds: 0,
      wordClickCount: 0, aiExampleCount: 0, aiArticleCount: 0, translateCount: 0,
      tipReadCount: 0, practiceCount: 0, practiceCorrectCount: 0
    };
  }

  /**
   * 累加当日学习行为计数（点词查词 / AI 例句 / AI 文章 / 全文翻译）。
   * 仅接受白名单列名，避免 SQL 注入；无记录时自动建当日行。
   */
  static async bumpDailyCounter(ctx: common.Context, column: string, delta: number): Promise<void> {
    if (delta <= 0) {
      return;
    }
    if (column !== 'word_click_count' && column !== 'ai_example_count'
      && column !== 'ai_article_count' && column !== 'translate_count'
      && column !== 'tip_read_count' && column !== 'practice_count'
      && column !== 'practice_correct_count') {
      return;
    }
    try {
      const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
      const day: string = todayKey();
      const now: number = Date.now();
      const sql: string = `INSERT INTO hx_daily_stat (stat_date, ${column}, updated_at, dirty) VALUES (?, ?, ?, 1)
        ON CONFLICT(stat_date) DO UPDATE SET ${column} = ${column} + excluded.${column},
        dirty = 1, updated_at = excluded.updated_at`;
      await store.executeSql(sql, [day, delta, now]);
    } catch (e) {
      console.warn(`bumpDailyCounter failed column=${column}: ${JSON.stringify(e)}`);
    }
  }

  /** 累加当日学习时长（秒）；单次上限 2 小时防止异常挂机 */
  static async addStudySeconds(ctx: common.Context, seconds: number): Promise<void> {
    if (seconds <= 0) {
      return;
    }
    const capped: number = Math.min(Math.round(seconds), 7200);
    try {
      const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
      const day: string = todayKey();
      const now: number = Date.now();
      const sql: string = `INSERT INTO hx_daily_stat (stat_date, duration_seconds, updated_at, dirty) VALUES (?, ?, ?, 1)
        ON CONFLICT(stat_date) DO UPDATE SET duration_seconds = duration_seconds + excluded.duration_seconds,
        dirty = 1, updated_at = excluded.updated_at`;
      await store.executeSql(sql, [day, capped, now]);
    } catch (e) {
      console.warn(`addStudySeconds failed: ${JSON.stringify(e)}`);
    }
  }

  static todayKey(): string {
    return todayKey();
  }

  static dateKey(offsetDays: number): string {
    return dateKey(offsetDays);
  }
}
