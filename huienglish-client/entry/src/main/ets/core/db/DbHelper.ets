import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const DB_NAME: string = 'huienglish.db';

const DDL: string[] = [
  `CREATE TABLE IF NOT EXISTS hx_vocab (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    word_id INTEGER NOT NULL,
    client_uuid TEXT NOT NULL DEFAULT '',
    learn_status TEXT NOT NULL DEFAULT 'learning',
    ease_factor REAL NOT NULL DEFAULT 2.5,
    interval_days INTEGER NOT NULL DEFAULT 0,
    due_at INTEGER NOT NULL DEFAULT 0,
    review_count INTEGER NOT NULL DEFAULT 0,
    lapse_count INTEGER NOT NULL DEFAULT 0,
    added_at INTEGER NOT NULL DEFAULT 0,
    mastered_at INTEGER,
    source_channel TEXT NOT NULL DEFAULT 'manual',
    context_sentence TEXT,
    note TEXT NOT NULL DEFAULT '',
    deleted_at INTEGER,
    updated_at INTEGER NOT NULL DEFAULT 0,
    dirty INTEGER NOT NULL DEFAULT 0,
    UNIQUE(word_id)
  )`,
  `CREATE TABLE IF NOT EXISTS hx_review_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    word_id INTEGER NOT NULL,
    client_uuid TEXT NOT NULL,
    review_grade INTEGER NOT NULL,
    review_mode TEXT NOT NULL DEFAULT 'flashcard',
    duration_ms INTEGER NOT NULL DEFAULT 0,
    reviewed_at INTEGER NOT NULL,
    synced INTEGER NOT NULL DEFAULT 0,
    UNIQUE(client_uuid)
  )`,
  `CREATE INDEX IF NOT EXISTS idx_review_log_reviewed_at ON hx_review_log(reviewed_at)`,
  `CREATE TABLE IF NOT EXISTS hx_daily_stat (
    stat_date TEXT PRIMARY KEY,
    new_word_count INTEGER NOT NULL DEFAULT 0,
    review_word_count INTEGER NOT NULL DEFAULT 0,
    correct_word_count INTEGER NOT NULL DEFAULT 0,
    duration_seconds INTEGER NOT NULL DEFAULT 0,
    word_click_count INTEGER NOT NULL DEFAULT 0,
    ai_example_count INTEGER NOT NULL DEFAULT 0,
    ai_article_count INTEGER NOT NULL DEFAULT 0,
    translate_count INTEGER NOT NULL DEFAULT 0,
    tip_read_count INTEGER NOT NULL DEFAULT 0,
    practice_count INTEGER NOT NULL DEFAULT 0,
    practice_correct_count INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0,
    dirty INTEGER NOT NULL DEFAULT 0
  )`,
  `CREATE TABLE IF NOT EXISTS hx_sync_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL DEFAULT ''
  )`,
  `CREATE TABLE IF NOT EXISTS hx_reading_progress (
    article_id INTEGER PRIMARY KEY,
    paragraph_index INTEGER NOT NULL DEFAULT 0,
    percent REAL NOT NULL DEFAULT 0,
    finished_at INTEGER,
    updated_at INTEGER NOT NULL DEFAULT 0
  )`,
  `CREATE TABLE IF NOT EXISTS hx_quiz_session (
    client_uuid TEXT PRIMARY KEY,
    batch_size INTEGER NOT NULL DEFAULT 0,
    question_count INTEGER NOT NULL DEFAULT 0,
    correct_count INTEGER NOT NULL DEFAULT 0,
    correct_rate REAL NOT NULL DEFAULT 0,
    mastered_count INTEGER NOT NULL DEFAULT 0,
    fuzzy_count INTEGER NOT NULL DEFAULT 0,
    forgot_count INTEGER NOT NULL DEFAULT 0,
    added_new_count INTEGER NOT NULL DEFAULT 0,
    existed_count INTEGER NOT NULL DEFAULT 0,
    add_failed_count INTEGER NOT NULL DEFAULT 0,
    started_at INTEGER NOT NULL DEFAULT 0,
    finished_at INTEGER NOT NULL DEFAULT 0,
    synced INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0
  )`,
  `CREATE TABLE IF NOT EXISTS hx_quiz_item (
    session_uuid TEXT NOT NULL,
    seq INTEGER NOT NULL DEFAULT 0,
    word_id INTEGER NOT NULL DEFAULT 0,
    mode TEXT NOT NULL DEFAULT 'en_to_zh',
    stem TEXT NOT NULL DEFAULT '',
    selected_label TEXT NOT NULL DEFAULT '',
    correct INTEGER NOT NULL DEFAULT 0,
    mark TEXT NOT NULL DEFAULT 'mastered',
    added_new INTEGER NOT NULL DEFAULT 0,
    existed_in_vocab INTEGER NOT NULL DEFAULT 0,
    add_failed INTEGER NOT NULL DEFAULT 0,
    answered_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (session_uuid, seq)
  )`,
  `CREATE INDEX IF NOT EXISTS idx_quiz_session_finished ON hx_quiz_session(finished_at)`
];

/** 旧版本本地库缺少的统计列：按需 ALTER TABLE 补齐，避免升级丢历史数据 */
const DAILY_STAT_COLUMNS: string[] = [
  'word_click_count',
  'ai_example_count',
  'ai_article_count',
  'translate_count',
  'tip_read_count',
  'practice_count',
  'practice_correct_count',
  'dirty'
];

export class DbHelper {
  private static store: relationalStore.RdbStore | null = null;

  static async getStore(ctx: common.Context): Promise<relationalStore.RdbStore> {
    if (DbHelper.store !== null) {
      return DbHelper.store;
    }
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const store: relationalStore.RdbStore = await relationalStore.getRdbStore(ctx, config);
    for (const sql of DDL) {
      await store.executeSql(sql);
    }
    await DbHelper.ensureDailyStatColumns(store);
    await DbHelper.ensureVocabSyncColumns(store);
    await DbHelper.markAllDirtyOnFirstUpgrade(store);
    DbHelper.store = store;
    return store;
  }

  /** 升级兼容：检测 hx_daily_stat 已有列，缺失的统计计数列自动补上 */
  private static async ensureDailyStatColumns(store: relationalStore.RdbStore): Promise<void> {
    try {
      const existing: Set<string> = new Set<string>();
      const rs: relationalStore.ResultSet = await store.querySql('PRAGMA table_info(hx_daily_stat)', []);
      while (rs.goToNextRow()) {
        existing.add(rs.getString(rs.getColumnIndex('name')));
      }
      rs.close();
      for (const col of DAILY_STAT_COLUMNS) {
        if (!existing.has(col)) {
          await store.executeSql(
            `ALTER TABLE hx_daily_stat ADD COLUMN ${col} INTEGER NOT NULL DEFAULT 0`, []);
        }
      }
    } catch (e) {
      console.warn(`ensureDailyStatColumns failed: ${JSON.stringify(e)}`);
    }
  }

  /** 升级兼容：旧版 hx_vocab 缺少 dirty 列，补列后才能增量同步 */
  private static async ensureVocabSyncColumns(store: relationalStore.RdbStore): Promise<void> {
    try {
      let hasDirty: boolean = false;
      const rs: relationalStore.ResultSet = await store.querySql('PRAGMA table_info(hx_vocab)', []);
      while (rs.goToNextRow()) {
        if (rs.getString(rs.getColumnIndex('name')) === 'dirty') {
          hasDirty = true;
        }
      }
      rs.close();
      if (!hasDirty) {
        await store.executeSql('ALTER TABLE hx_vocab ADD COLUMN dirty INTEGER NOT NULL DEFAULT 0', []);
      }
    } catch (e) {
      console.warn(`ensureVocabSyncColumns failed: ${JSON.stringify(e)}`);
    }
  }

  /** 首次引入同步时把历史生词与日报标记为待上传，保证老数据也能进云端报表 */
  private static async markAllDirtyOnFirstUpgrade(store: relationalStore.RdbStore): Promise<void> {
    try {
      let migrated: boolean = false;
      const rs: relationalStore.ResultSet = await store.querySql(
        "SELECT value FROM hx_sync_meta WHERE key = 'dirty_migrated_v1'", []);
      if (rs.goToNextRow()) {
        migrated = rs.getString(rs.getColumnIndex('value')) === '1';
      }
      rs.close();
      if (migrated) {
        return;
      }
      await store.executeSql('UPDATE hx_vocab SET dirty = 1', []);
      await store.executeSql('UPDATE hx_daily_stat SET dirty = 1', []);
      await store.executeSql(
        "INSERT OR REPLACE INTO hx_sync_meta (key, value) VALUES ('dirty_migrated_v1', '1')", []);
    } catch (e) {
      console.warn(`markAllDirtyOnFirstUpgrade failed: ${JSON.stringify(e)}`);
    }
  }
}
