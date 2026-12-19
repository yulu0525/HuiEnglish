-- 单词测评云端记录：每批测评汇总 + 逐词明细（题型、作答、掌握/模糊/忘记标记、是否加入生词本）
-- 同一用户同一 client_uuid 幂等，客户端离线重试不会重复入库。

CREATE TABLE IF NOT EXISTS hx_quiz_session (
  id                 BIGINT       NOT NULL AUTO_INCREMENT COMMENT '测评批次 ID',
  user_id            BIGINT       NOT NULL COMMENT '用户 ID',
  client_uuid        VARCHAR(64)  NOT NULL COMMENT '客户端生成的批次唯一标识（幂等键）',
  batch_size         INT          NOT NULL DEFAULT 0 COMMENT '配置的每批测评数量',
  question_count     INT          NOT NULL DEFAULT 0 COMMENT '实际题数',
  correct_count      INT          NOT NULL DEFAULT 0 COMMENT '答对题数',
  correct_rate       DECIMAL(5,2) NOT NULL DEFAULT 0.00 COMMENT '正确率（百分数 0-100）',
  mastered_count     INT          NOT NULL DEFAULT 0 COMMENT '标记掌握数量',
  fuzzy_count        INT          NOT NULL DEFAULT 0 COMMENT '标记模糊数量',
  forgot_count       INT          NOT NULL DEFAULT 0 COMMENT '标记忘记数量',
  added_new_count    INT          NOT NULL DEFAULT 0 COMMENT '本次新加入生词本数量',
  existed_count      INT          NOT NULL DEFAULT 0 COMMENT '答错/忘记但原本已在生词本数量',
  add_failed_count   INT          NOT NULL DEFAULT 0 COMMENT '加入生词本失败数量',
  started_at         DATETIME(3)  NULL COMMENT '开始时间',
  finished_at        DATETIME(3)  NULL COMMENT '完成时间',
  created_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uk_quiz_session_user_uuid (user_id, client_uuid),
  KEY idx_quiz_session_user_time (user_id, finished_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='单词测评批次记录';

CREATE TABLE IF NOT EXISTS hx_quiz_item (
  id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '测评明细 ID',
  user_id           BIGINT       NOT NULL COMMENT '用户 ID',
  session_id        BIGINT       NOT NULL COMMENT '测评批次 ID',
  session_uuid      VARCHAR(64)  NOT NULL COMMENT '测评批次客户端唯一标识',
  seq               INT          NOT NULL DEFAULT 0 COMMENT '题目序号（从 0 开始）',
  word_id           BIGINT       NOT NULL COMMENT '单词 ID',
  mode              VARCHAR(16)  NOT NULL DEFAULT 'en_to_zh' COMMENT '题型：en_to_zh 看英文选中文 / zh_to_en 看中文选英文',
  stem              VARCHAR(300) NOT NULL DEFAULT '' COMMENT '题干',
  selected_label    VARCHAR(500) NOT NULL DEFAULT '' COMMENT '用户选择的选项文本',
  correct           TINYINT      NOT NULL DEFAULT 0 COMMENT '是否答对：1 是 0 否',
  mark              VARCHAR(16)  NOT NULL DEFAULT 'mastered' COMMENT '标记：mastered 掌握 / fuzzy 模糊 / forgot 忘记',
  added_new         TINYINT      NOT NULL DEFAULT 0 COMMENT '本次是否新加入生词本',
  existed_in_vocab  TINYINT      NOT NULL DEFAULT 0 COMMENT '答错或忘记但原本已在生词本',
  add_failed        TINYINT      NOT NULL DEFAULT 0 COMMENT '加入生词本是否失败',
  answered_at       DATETIME(3)  NULL COMMENT '作答时间',
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uk_quiz_item_user_session_seq (user_id, session_uuid, seq),
  KEY idx_quiz_item_user_word (user_id, word_id),
  KEY idx_quiz_item_session (session_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='单词测评逐词明细';
