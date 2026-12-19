import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { DbHelper } from '../db/DbHelper';
import { ApiClient, QuizItemPayload, QuizSessionPayload, QuizSessionView } from '../http/ApiClient';

export interface QuizSessionRow {
  clientUuid: string;
  batchSize: number;
  questionCount: number;
  correctCount: number;
  correctRate: number;
  masteredCount: number;
  fuzzyCount: number;
  forgotCount: number;
  addedNewCount: number;
  existedCount: number;
  addFailedCount: number;
  startedAt: number;
  finishedAt: number;
  synced: boolean;
}

/**
 * 单词测评记录本地存储 + 云端同步：
 * - 每次测评结束先写本地 hx_quiz_session / hx_quiz_item（synced=0），离线也不丢失；
 * - pushPending 把未同步批次上传 /api/v1/quiz/sessions（服务端按 clientUuid 幂等），成功后标记 synced=1；
 * - pullRecent 拉取云端最近批次并合并回本地，实现跨设备历史记录；
 * - listRecent 提供本机最近测评汇总展示。
 */
export class QuizStore {
  private static pushing: Promise<number> | null = null;

  static newSessionUuid(): string {
    return util.generateRandomUUID(true);
  }

  static async saveSession(ctx: common.Context, session: QuizSessionPayload): Promise<void> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const now: number = Date.now();
    let correctCount: number = 0;
    let masteredCount: number = 0;
    let fuzzyCount: number = 0;
    let forgotCount: number = 0;
    let addedNewCount: number = 0;
    let existedCount: number = 0;
    let addFailedCount: number = 0;
    for (const item of session.items) {
      if (item.correct) {
        correctCount += 1;
      }
      if (item.mark === 'mastered') {
        masteredCount += 1;
      } else if (item.mark === 'fuzzy') {
        fuzzyCount += 1;
      } else {
        forgotCount += 1;
      }
      if (item.addedNew) {
        addedNewCount += 1;
      }
      if (item.existedInVocab) {
        existedCount += 1;
      }
      if (item.addFailed) {
        addFailedCount += 1;
      }
    }
    const questionCount: number = session.items.length;
    const correctRate: number = questionCount > 0
      ? Math.round(correctCount * 10000 / questionCount) / 100
      : 0;
    await store.executeSql(
      `INSERT OR REPLACE INTO hx_quiz_session
        (client_uuid, batch_size, question_count, correct_count, correct_rate, mastered_count, fuzzy_count,
         forgot_count, added_new_count, existed_count, add_failed_count, started_at, finished_at, synced, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)`,
      [session.clientUuid, session.batchSize, questionCount, correctCount, correctRate, masteredCount,
        fuzzyCount, forgotCount, addedNewCount, existedCount, addFailedCount, session.startedAt,
        session.finishedAt, now]);
    await store.executeSql('DELETE FROM hx_quiz_item WHERE session_uuid = ?', [session.clientUuid]);
    for (let i = 0; i < session.items.length; i++) {
      const item: QuizItemPayload = session.items[i];
      await store.executeSql(
        `INSERT OR REPLACE INTO hx_quiz_item
          (session_uuid, seq, word_id, mode, stem, selected_label, correct, mark, added_new,
           existed_in_vocab, add_failed, answered_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [session.clientUuid, i, item.wordId, item.mode, item.stem, item.selectedLabel,
          item.correct ? 1 : 0, item.mark, item.addedNew ? 1 : 0, item.existedInVocab ? 1 : 0,
          item.addFailed ? 1 : 0, item.answeredAt]);
    }
  }

  private static async loadItems(store: relationalStore.RdbStore, sessionUuid: string): Promise<QuizItemPayload[]> {
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT seq, word_id, mode, stem, selected_label, correct, mark, added_new, existed_in_vocab,
        add_failed, answered_at FROM hx_quiz_item WHERE session_uuid = ? ORDER BY seq ASC`, [sessionUuid]);
    const items: QuizItemPayload[] = [];
    while (rs.goToNextRow()) {
      items.push({
        seq: rs.getLong(rs.getColumnIndex('seq')),
        wordId: rs.getLong(rs.getColumnIndex('word_id')),
        mode: rs.getString(rs.getColumnIndex('mode')),
        stem: rs.getString(rs.getColumnIndex('stem')),
        selectedLabel: rs.getString(rs.getColumnIndex('selected_label')),
        correct: rs.getLong(rs.getColumnIndex('correct')) === 1,
        mark: rs.getString(rs.getColumnIndex('mark')),
        addedNew: rs.getLong(rs.getColumnIndex('added_new')) === 1,
        existedInVocab: rs.getLong(rs.getColumnIndex('existed_in_vocab')) === 1,
        addFailed: rs.getLong(rs.getColumnIndex('add_failed')) === 1,
        answeredAt: rs.getLong(rs.getColumnIndex('answered_at'))
      });
    }
    rs.close();
    return items;
  }

  static async listPending(ctx: common.Context, limit: number = 20): Promise<QuizSessionPayload[]> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT client_uuid, batch_size, started_at, finished_at FROM hx_quiz_session
       WHERE synced = 0 ORDER BY finished_at ASC LIMIT ?`, [limit]);
    const out: QuizSessionPayload[] = [];
    while (rs.goToNextRow()) {
      const uuid: string = rs.getString(rs.getColumnIndex('client_uuid'));
      const batchSize: number = rs.getLong(rs.getColumnIndex('batch_size'));
      const startedAt: number = rs.getLong(rs.getColumnIndex('started_at'));
      const finishedAt: number = rs.getLong(rs.getColumnIndex('finished_at'));
      out.push({
        clientUuid: uuid,
        batchSize: batchSize,
        startedAt: startedAt,
        finishedAt: finishedAt,
        items: []
      });
    }
    rs.close();
    const completed: QuizSessionPayload[] = [];
    for (const s of out) {
      s.items = await QuizStore.loadItems(store, s.clientUuid);
      completed.push(s);
    }
    return completed;
  }

  /** 把本地未同步批次推送到云端；返回本次成功上传的批次数，失败保留 synced=0 待下次重试 */
  static async pushPending(ctx: common.Context): Promise<number> {
    if (ctx === null || !ApiClient.isLoggedIn()) {
      return 0;
    }
    if (QuizStore.pushing !== null) {
      return QuizStore.pushing;
    }
    const task: Promise<number> = QuizStore.doPushPending(ctx);
    QuizStore.pushing = task;
    try {
      return await task;
    } finally {
      QuizStore.pushing = null;
    }
  }

  private static async doPushPending(ctx: common.Context): Promise<number> {
    let pushed: number = 0;
    try {
      const pending: QuizSessionPayload[] = await QuizStore.listPending(ctx);
      for (const s of pending) {
        try {
          await ApiClient.saveQuizSession(s);
          await QuizStore.markSynced(ctx, s.clientUuid);
          pushed += 1;
        } catch (e) {
          console.warn(`quiz push failed uuid=${s.clientUuid}: ${JSON.stringify(e)}`);
          break;
        }
      }
    } catch (e) {
      console.warn(`quiz pushPending failed: ${JSON.stringify(e)}`);
    }
    return pushed;
  }

  static async markSynced(ctx: common.Context, clientUuid: string): Promise<void> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    await store.executeSql('UPDATE hx_quiz_session SET synced = 1, updated_at = ? WHERE client_uuid = ?',
      [Date.now(), clientUuid]);
  }

  /** 拉取云端最近测评并合并到本地（跨设备历史）；失败静默保留本地数据 */
  static async pullRecent(ctx: common.Context, limit: number = 20): Promise<number> {
    if (ctx === null || !ApiClient.isLoggedIn()) {
      return 0;
    }
    try {
      const list: QuizSessionView[] = await ApiClient.listQuizSessions(limit);
      if (list === undefined || list === null) {
        return 0;
      }
      const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
      const now: number = Date.now();
      let merged: number = 0;
      for (const s of list) {
        await store.executeSql(
          `INSERT OR REPLACE INTO hx_quiz_session
            (client_uuid, batch_size, question_count, correct_count, correct_rate, mastered_count, fuzzy_count,
             forgot_count, added_new_count, existed_count, add_failed_count, started_at, finished_at, synced, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?)`,
          [s.clientUuid, s.batchSize, s.questionCount, s.correctCount, s.correctRate, s.masteredCount,
            s.fuzzyCount, s.forgotCount, s.addedNewCount, s.existedCount, s.addFailedCount, s.startedAt,
            s.finishedAt, now]);
        await store.executeSql('DELETE FROM hx_quiz_item WHERE session_uuid = ?', [s.clientUuid]);
        const items: QuizItemPayload[] = s.items === undefined || s.items === null ? [] : s.items;
        for (let i = 0; i < items.length; i++) {
          const item: QuizItemPayload = items[i];
          await store.executeSql(
            `INSERT OR REPLACE INTO hx_quiz_item
              (session_uuid, seq, word_id, mode, stem, selected_label, correct, mark, added_new,
               existed_in_vocab, add_failed, answered_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
            [s.clientUuid, i, item.wordId, item.mode, item.stem, item.selectedLabel,
              item.correct ? 1 : 0, item.mark, item.addedNew ? 1 : 0, item.existedInVocab ? 1 : 0,
              item.addFailed ? 1 : 0, item.answeredAt]);
        }
        merged += 1;
      }
      return merged;
    } catch (e) {
      console.warn(`quiz pullRecent failed: ${JSON.stringify(e)}`);
      return 0;
    }
  }

  static async listRecent(ctx: common.Context, limit: number = 5): Promise<QuizSessionRow[]> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const rs: relationalStore.ResultSet = await store.querySql(
      `SELECT client_uuid, batch_size, question_count, correct_count, correct_rate, mastered_count,
        fuzzy_count, forgot_count, added_new_count, existed_count, add_failed_count, started_at,
        finished_at, synced FROM hx_quiz_session ORDER BY finished_at DESC, updated_at DESC LIMIT ?`, [limit]);
    const rows: QuizSessionRow[] = [];
    while (rs.goToNextRow()) {
      rows.push({
        clientUuid: rs.getString(rs.getColumnIndex('client_uuid')),
        batchSize: rs.getLong(rs.getColumnIndex('batch_size')),
        questionCount: rs.getLong(rs.getColumnIndex('question_count')),
        correctCount: rs.getLong(rs.getColumnIndex('correct_count')),
        correctRate: rs.getDouble(rs.getColumnIndex('correct_rate')),
        masteredCount: rs.getLong(rs.getColumnIndex('mastered_count')),
        fuzzyCount: rs.getLong(rs.getColumnIndex('fuzzy_count')),
        forgotCount: rs.getLong(rs.getColumnIndex('forgot_count')),
        addedNewCount: rs.getLong(rs.getColumnIndex('added_new_count')),
        existedCount: rs.getLong(rs.getColumnIndex('existed_count')),
        addFailedCount: rs.getLong(rs.getColumnIndex('add_failed_count')),
        startedAt: rs.getLong(rs.getColumnIndex('started_at')),
        finishedAt: rs.getLong(rs.getColumnIndex('finished_at')),
        synced: rs.getLong(rs.getColumnIndex('synced')) === 1
      });
    }
    rs.close();
    return rows;
  }

  static async pendingCount(ctx: common.Context): Promise<number> {
    const store: relationalStore.RdbStore = await DbHelper.getStore(ctx);
    const rs: relationalStore.ResultSet = await store.querySql(
      'SELECT COUNT(*) AS c FROM hx_quiz_session WHERE synced = 0', []);
    let count: number = 0;
    if (rs.goToNextRow()) {
      count = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    return count;
  }
}
