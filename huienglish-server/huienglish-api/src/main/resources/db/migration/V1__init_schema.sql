-- =====================================================================
-- 慧英语 HuiEnglish · 初始化表结构（MySQL 8.0 / InnoDB / utf8mb4）
-- 命名规范：hx_ 前缀 · 小写下划线 · 主键 id · 外键 <实体>_id
--           布尔 is_ · 时间 _at / _date · 数量 _count · 时长 _ms / _seconds
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 账号域
-- ---------------------------------------------------------------------
CREATE TABLE hx_user (
  id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '用户ID',
  phone             VARCHAR(20)  NULL COMMENT '手机号（华为登录未授权手机号时为空）',
  password_hash     VARCHAR(255) NULL COMMENT '密码哈希（Argon2id）',
  nickname          VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '昵称',
  avatar_url        VARCHAR(512) NOT NULL DEFAULT '' COMMENT '头像地址',
  learn_goal        VARCHAR(255) NOT NULL DEFAULT '' COMMENT '学习目标',
  cefr_level        VARCHAR(8)   NOT NULL DEFAULT 'B1' COMMENT 'CEFR 等级',
  token_version     INT          NOT NULL DEFAULT 0 COMMENT '令牌版本，改密/注销后 +1 使旧令牌失效',
  is_active         TINYINT(1)   NOT NULL DEFAULT 1 COMMENT '是否启用',
  deleted_at        DATETIME(3)  NULL COMMENT '注销软删时间（30 天冷静期）',
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_user_phone (phone),
  KEY idx_user_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='用户';

CREATE TABLE hx_user_session (
  id                 BIGINT       NOT NULL AUTO_INCREMENT COMMENT '会话ID',
  user_id            BIGINT       NOT NULL COMMENT '用户ID',
  refresh_token_hash VARCHAR(128) NOT NULL COMMENT '刷新令牌 SHA-256',
  device_name        VARCHAR(128) NOT NULL DEFAULT '' COMMENT '设备名称',
  device_id          VARCHAR(128) NOT NULL DEFAULT '' COMMENT '设备标识',
  ip_address         VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '登录IP',
  expires_at         DATETIME(3)  NOT NULL COMMENT '过期时间',
  revoked_at         DATETIME(3)  NULL COMMENT '吊销时间',
  created_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_user_session_refresh_token_hash (refresh_token_hash),
  KEY idx_user_session_user_id (user_id, revoked_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='登录会话';

CREATE TABLE hx_user_huawei (
  id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id     BIGINT       NOT NULL COMMENT '用户ID',
  openid      VARCHAR(128) NOT NULL COMMENT '华为 openid',
  unionid     VARCHAR(128) NOT NULL DEFAULT '' COMMENT '华为 unionid',
  phone       VARCHAR(20)  NOT NULL DEFAULT '' COMMENT '华为账号绑定手机号',
  created_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_user_huawei_openid (openid),
  UNIQUE KEY uk_user_huawei_user_id (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='华为账号绑定';

CREATE TABLE hx_user_setting (
  id              BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id         BIGINT      NOT NULL COMMENT '用户ID',
  daily_word_goal INT         NOT NULL DEFAULT 20 COMMENT '每日新词目标',
  accent_type     VARCHAR(16) NOT NULL DEFAULT 'en-GB' COMMENT '口音偏好 en-GB / en-US',
  theme_code      VARCHAR(16) NOT NULL DEFAULT 'light' COMMENT '主题 light / dark / auto',
  created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_user_setting_user_id (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='用户设置';

-- ---------------------------------------------------------------------
-- 2. 额度与 AI 域
-- ---------------------------------------------------------------------
CREATE TABLE hx_quota_plan (
  id                      BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  plan_code               VARCHAR(32) NOT NULL COMMENT '套餐编码 free / plus / custom',
  plan_name               VARCHAR(64) NOT NULL COMMENT '套餐名称',
  daily_article_quota     INT         NOT NULL DEFAULT 2 COMMENT '每日 AI 文章篇数',
  monthly_token_quota     BIGINT      NOT NULL DEFAULT 300000 COMMENT '每月 token 额度',
  daily_speech_quota      INT         NOT NULL DEFAULT 10 COMMENT '每日口语评测次数',
  max_tokens_per_request  INT         NOT NULL DEFAULT 1200 COMMENT '单次请求最大输出 tokens',
  is_enabled              TINYINT(1)  NOT NULL DEFAULT 1 COMMENT '是否启用',
  created_at              DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at              DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_quota_plan_plan_code (plan_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='额度套餐';

CREATE TABLE hx_user_quota (
  id                  BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id             BIGINT      NOT NULL COMMENT '用户ID',
  plan_code           VARCHAR(32) NOT NULL DEFAULT 'free' COMMENT '套餐编码',
  monthly_token_quota BIGINT      NOT NULL DEFAULT 300000 COMMENT '本月 token 总额度',
  monthly_token_used  BIGINT      NOT NULL DEFAULT 0 COMMENT '本月已用 token',
  quota_month         VARCHAR(7)  NOT NULL COMMENT '额度月份 YYYY-MM',
  daily_article_quota INT         NOT NULL DEFAULT 2 COMMENT '今日文章额度',
  daily_article_used  INT         NOT NULL DEFAULT 0 COMMENT '今日文章已用',
  daily_speech_quota  INT         NOT NULL DEFAULT 10 COMMENT '今日口语评测额度',
  daily_speech_used   INT         NOT NULL DEFAULT 0 COMMENT '今日口语评测已用',
  quota_date          DATE        NOT NULL COMMENT '额度日期',
  created_at          DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at          DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_user_quota_user_id (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='用户额度';

CREATE TABLE hx_ai_provider (
  id                    BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  provider_name         VARCHAR(64)  NOT NULL COMMENT '显示名称',
  provider_type         VARCHAR(32)  NOT NULL COMMENT 'qwen / deepseek / openai_compat',
  base_url              VARCHAR(255) NOT NULL COMMENT '接口 BaseURL',
  model_name            VARCHAR(64)  NOT NULL COMMENT '模型名称',
  key_cipher            VARCHAR(512) NOT NULL COMMENT 'API Key 密文（AES-256-GCM）',
  temperature           DECIMAL(3,2) NOT NULL DEFAULT 0.70 COMMENT '温度',
  max_tokens            INT          NOT NULL DEFAULT 1200 COMMENT '最大输出 tokens',
  is_stream             TINYINT(1)   NOT NULL DEFAULT 1 COMMENT '是否流式',
  is_enabled            TINYINT(1)   NOT NULL DEFAULT 1 COMMENT '是否启用',
  is_default            TINYINT(1)   NOT NULL DEFAULT 0 COMMENT '是否默认',
  last_test_at          DATETIME(3)  NULL COMMENT '最近测试时间',
  is_last_test_passed   TINYINT(1)   NULL COMMENT '最近测试是否通过',
  created_at            DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at            DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  KEY idx_ai_provider_type (provider_type, is_enabled)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='AI 模型配置（运营后台维护）';

CREATE TABLE hx_ai_usage (
  id                BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id           BIGINT      NOT NULL COMMENT '用户ID',
  provider_id       BIGINT      NOT NULL COMMENT '模型配置ID',
  model_name        VARCHAR(64) NOT NULL DEFAULT '' COMMENT '模型名称',
  request_id        VARCHAR(64) NOT NULL DEFAULT '' COMMENT '请求链路ID',
  usage_scene       VARCHAR(32) NOT NULL COMMENT '使用场景 article/explain/chat/rewrite/root_story',
  prompt_tokens     INT         NOT NULL DEFAULT 0 COMMENT '输入 tokens',
  completion_tokens INT         NOT NULL DEFAULT 0 COMMENT '输出 tokens',
  duration_ms       INT         NOT NULL DEFAULT 0 COMMENT '耗时毫秒',
  is_ok             TINYINT(1)  NOT NULL DEFAULT 1 COMMENT '是否成功',
  error_code        VARCHAR(32) NOT NULL DEFAULT '' COMMENT '失败错误码',
  created_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  PRIMARY KEY (id),
  KEY idx_ai_usage_user_created (user_id, created_at),
  KEY idx_ai_usage_provider_created (provider_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='AI 调用流水';

-- ---------------------------------------------------------------------
-- 3. 学习数据域（客户端同步）
-- ---------------------------------------------------------------------
CREATE TABLE hx_vocab (
  id               BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id          BIGINT       NOT NULL COMMENT '用户ID',
  word_id          BIGINT       NOT NULL COMMENT '单词ID',
  client_uuid      VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '客户端生成 UUID',
  learn_status     VARCHAR(16)  NOT NULL DEFAULT 'new' COMMENT 'new / learning / mastered',
  ease_factor      DECIMAL(4,2) NOT NULL DEFAULT 2.50 COMMENT 'SM-2 难度因子 1.30-2.80',
  interval_days    INT          NOT NULL DEFAULT 0 COMMENT '复习间隔天数',
  due_at           DATETIME(3)  NULL COMMENT '下次复习时间',
  review_count     INT          NOT NULL DEFAULT 0 COMMENT '复习次数',
  lapse_count      INT          NOT NULL DEFAULT 0 COMMENT '遗忘次数',
  mastered_at      DATETIME(3)  NULL COMMENT '掌握时间',
  added_at         DATETIME(3)  NOT NULL COMMENT '首次加入生词本时间',
  source_channel   VARCHAR(32)  NOT NULL DEFAULT 'manual' COMMENT '来源 reading / manual / ai_article / scene',
  context_sentence TEXT         NULL COMMENT '遇词原句',
  scene_id         BIGINT       NULL COMMENT '来源场景ID',
  note             VARCHAR(500) NOT NULL DEFAULT '' COMMENT '用户笔记',
  rev              BIGINT       NOT NULL DEFAULT 0 COMMENT '同步版本号',
  deleted_at       DATETIME(3)  NULL COMMENT '软删时间（同步墓碑）',
  created_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_vocab_user_word (user_id, word_id),
  KEY idx_vocab_user_updated (user_id, updated_at, id),
  KEY idx_vocab_due_at (user_id, due_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='生词本';

CREATE TABLE hx_review_log (
  id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id      BIGINT      NOT NULL COMMENT '用户ID',
  word_id      BIGINT      NOT NULL COMMENT '单词ID',
  client_uuid  VARCHAR(64) NOT NULL COMMENT '客户端生成 UUID（幂等去重）',
  review_grade TINYINT     NOT NULL COMMENT '评分 0-5：0忘记 2模糊 4认识 5熟练',
  review_mode  VARCHAR(16) NOT NULL DEFAULT 'flashcard' COMMENT '复习方式 flashcard / spelling / listen',
  duration_ms  INT         NOT NULL DEFAULT 0 COMMENT '本次耗时毫秒',
  reviewed_at  DATETIME(3) NOT NULL COMMENT '复习时间（客户端时间）',
  created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '入库时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_review_user_uuid (user_id, client_uuid),
  KEY idx_review_user_reviewed (user_id, reviewed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='复习流水（只追加）';

CREATE TABLE hx_reading_progress (
  id              BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id         BIGINT       NOT NULL COMMENT '用户ID',
  article_id      BIGINT       NOT NULL COMMENT '文章ID',
  paragraph_index INT          NOT NULL DEFAULT 0 COMMENT '当前段落序号',
  percent         DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '阅读进度百分比',
  finished_at     DATETIME(3)  NULL COMMENT '读完时间',
  rev             BIGINT       NOT NULL DEFAULT 0 COMMENT '同步版本号',
  created_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_reading_progress_user_article (user_id, article_id),
  KEY idx_reading_progress_user_updated (user_id, updated_at, id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='阅读进度';

CREATE TABLE hx_daily_stat (
  id                 BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id            BIGINT      NOT NULL COMMENT '用户ID',
  stat_date          DATE        NOT NULL COMMENT '统计日期（用户时区）',
  new_word_count     INT         NOT NULL DEFAULT 0 COMMENT '新学词数',
  review_word_count  INT         NOT NULL DEFAULT 0 COMMENT '复习词数',
  correct_word_count INT         NOT NULL DEFAULT 0 COMMENT '正确数（grade>=4）',
  duration_seconds   INT         NOT NULL DEFAULT 0 COMMENT '学习时长（秒）',
  created_at         DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at         DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_daily_stat_user_date (user_id, stat_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='每日学习聚合';

-- ---------------------------------------------------------------------
-- 4. 报表快照
-- ---------------------------------------------------------------------
CREATE TABLE hx_report_daily (
  id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id      BIGINT      NOT NULL COMMENT '用户ID',
  period_key   VARCHAR(16) NOT NULL COMMENT '周期 YYYY-MM-DD',
  payload_json JSON        NOT NULL COMMENT '报表快照',
  created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_report_daily_user_period (user_id, period_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='日报快照';

CREATE TABLE hx_report_weekly (
  id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id      BIGINT      NOT NULL COMMENT '用户ID',
  period_key   VARCHAR(16) NOT NULL COMMENT '周期 YYYY-Www',
  payload_json JSON        NOT NULL COMMENT '报表快照',
  created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_report_weekly_user_period (user_id, period_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='周报快照';

CREATE TABLE hx_report_monthly (
  id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id      BIGINT      NOT NULL COMMENT '用户ID',
  period_key   VARCHAR(16) NOT NULL COMMENT '周期 YYYY-MM',
  payload_json JSON        NOT NULL COMMENT '报表快照',
  created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_report_monthly_user_period (user_id, period_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='月报快照';

CREATE TABLE hx_report_yearly (
  id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id      BIGINT      NOT NULL COMMENT '用户ID',
  period_key   VARCHAR(16) NOT NULL COMMENT '周期 YYYY',
  payload_json JSON        NOT NULL COMMENT '报表快照',
  created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_report_yearly_user_period (user_id, period_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='年报快照';

-- ---------------------------------------------------------------------
-- 5. 口语评测
-- ---------------------------------------------------------------------
CREATE TABLE hx_speech_score (
  id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  user_id           BIGINT       NOT NULL COMMENT '用户ID',
  word_id           BIGINT       NULL COMMENT '关联单词ID（整句练习可为空）',
  accuracy_score    DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '准确度',
  fluency_score     DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '流利度',
  completeness_score DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '完整度',
  overall_score     DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '综合分',
  audio_url         VARCHAR(512) NOT NULL DEFAULT '' COMMENT '录音地址',
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  PRIMARY KEY (id),
  KEY idx_speech_score_user_created (user_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='跟读评分记录';

-- ---------------------------------------------------------------------
-- 6. 内容域（词库 / 词根 / 场景 / 文章）
-- ---------------------------------------------------------------------
CREATE TABLE hx_word (
  id              BIGINT       NOT NULL COMMENT '单词ID（内容包固定ID）',
  spelling        VARCHAR(64)  NOT NULL COMMENT '拼写',
  lemma           VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '词元',
  phonetic_uk     VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '英式音标',
  phonetic_us     VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '美式音标',
  part_of_speech  VARCHAR(32)  NOT NULL DEFAULT '' COMMENT '词性',
  meaning_zh      VARCHAR(512) NOT NULL DEFAULT '' COMMENT '中文释义',
  cefr_level      VARCHAR(8)   NOT NULL DEFAULT 'A1' COMMENT 'CEFR 等级',
  freq_rank       INT          NOT NULL DEFAULT 0 COMMENT '词频排名',
  root_id         BIGINT       NULL COMMENT '主词根ID',
  etymology       VARCHAR(1024) NOT NULL DEFAULT '' COMMENT '词源说明',
  syllables       VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '音节划分 re·ten·tion',
  stress_position INT          NOT NULL DEFAULT 0 COMMENT '重读音节序号（从 0 起）',
  audio_uk        VARCHAR(512) NOT NULL DEFAULT '' COMMENT '英音音频地址',
  audio_us        VARCHAR(512) NOT NULL DEFAULT '' COMMENT '美音音频地址',
  created_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_word_spelling (spelling),
  KEY idx_word_lemma (lemma),
  KEY idx_word_freq_rank (freq_rank)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='单词表';

CREATE TABLE hx_word_example (
  id              BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  word_id         BIGINT       NOT NULL COMMENT '单词ID',
  sentence_en     VARCHAR(512) NOT NULL COMMENT '英文例句',
  translation_zh  VARCHAR(512) NOT NULL DEFAULT '' COMMENT '中文翻译',
  audio_url       VARCHAR(512) NOT NULL DEFAULT '' COMMENT '例句音频',
  example_source  VARCHAR(32)  NOT NULL DEFAULT 'self' COMMENT '来源 self / tatoeba',
  created_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  KEY idx_word_example_word_id (word_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='例句';

CREATE TABLE hx_root (
  id               BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  root_type        VARCHAR(16)  NOT NULL COMMENT 'root / prefix / suffix',
  root_text        VARCHAR(64)  NOT NULL COMMENT '词根文本',
  meaning_zh       VARCHAR(255) NOT NULL COMMENT '中文含义',
  origin_zh        VARCHAR(255) NOT NULL DEFAULT '' COMMENT '来源说明',
  story_zh         TEXT         NULL COMMENT '词根故事',
  difficulty_level VARCHAR(16)  NOT NULL DEFAULT 'basic' COMMENT '难度 basic / medium / advanced',
  created_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_root_type_text (root_type, root_text)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='词根词缀';

CREATE TABLE hx_word_root (
  id               BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  word_id          BIGINT       NOT NULL COMMENT '单词ID',
  root_id          BIGINT       NOT NULL COMMENT '词根ID',
  morpheme_meaning VARCHAR(255) NOT NULL DEFAULT '' COMMENT '该词中语素含义',
  created_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_word_root_word_root (word_id, root_id),
  KEY idx_word_root_root_id (root_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='单词×词根';

CREATE TABLE hx_scene (
  id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  scene_name  VARCHAR(64)  NOT NULL COMMENT '场景名称',
  category    VARCHAR(32)  NOT NULL COMMENT '场景分类 daily / office / travel / exam',
  color_code  VARCHAR(16)  NOT NULL DEFAULT '' COMMENT '主题色',
  description VARCHAR(255) NOT NULL DEFAULT '' COMMENT '场景说明',
  created_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_scene_name (scene_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='场景';

CREATE TABLE hx_scene_word (
  id                BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
  scene_id          BIGINT      NOT NULL COMMENT '场景ID',
  word_id           BIGINT      NOT NULL COMMENT '单词ID',
  importance_weight INT         NOT NULL DEFAULT 50 COMMENT '场景重要度 0-100',
  created_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_scene_word_scene_word (scene_id, word_id),
  KEY idx_scene_word_word_id (word_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='场景×单词';

CREATE TABLE hx_article (
  id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  title             VARCHAR(255) NOT NULL COMMENT '标题',
  cefr_level        VARCHAR(8)   NOT NULL DEFAULT 'B1' COMMENT 'CEFR 等级',
  estimated_minutes INT          NOT NULL DEFAULT 5 COMMENT '预计阅读分钟',
  content_json      JSON         NOT NULL COMMENT '正文（段落数组）',
  tags_json         JSON         NULL COMMENT '标签数组',
  cover_url         VARCHAR(512) NOT NULL DEFAULT '' COMMENT '封面地址',
  article_source    VARCHAR(16)  NOT NULL DEFAULT 'preset' COMMENT 'preset 内置 / ai 生成 / user 导入',
  provider_id       BIGINT       NULL COMMENT '生成所用模型配置ID',
  model_name        VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '生成模型名称',
  prompt_hash       VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '提示词哈希（用于重新生成去重）',
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  updated_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
  PRIMARY KEY (id),
  KEY idx_article_source_cefr (article_source, cefr_level)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='阅读文章';

-- 客户端本地缓存表（服务端仅保留 DDL 以保持端云表名一致）
CREATE TABLE hx_tts_cache (
  id             BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
  text_hash      VARCHAR(64)  NOT NULL COMMENT 'text+voice+engine 哈希',
  voice_code     VARCHAR(32)  NOT NULL DEFAULT '' COMMENT '音色编码',
  engine_code    VARCHAR(32)  NOT NULL DEFAULT '' COMMENT '引擎编码',
  file_path      VARCHAR(512) NOT NULL DEFAULT '' COMMENT '本地文件路径',
  file_size_bytes BIGINT      NOT NULL DEFAULT 0 COMMENT '文件字节数',
  last_play_at   DATETIME(3)  NULL COMMENT '最近播放时间',
  created_at     DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
  PRIMARY KEY (id),
  UNIQUE KEY uk_tts_cache_text_voice_engine (text_hash, voice_code, engine_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='发音缓存索引';
