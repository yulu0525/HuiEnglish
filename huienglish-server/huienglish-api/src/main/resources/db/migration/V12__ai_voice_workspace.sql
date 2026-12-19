-- AI 语音工作台：项目、主题（围绕主题持续追加）与记录（语音转写 / 事务 / 想法 / 事项 / 文件）
CREATE TABLE IF NOT EXISTS hx_ai_project (
  id          BIGINT NOT NULL AUTO_INCREMENT COMMENT '项目 ID',
  user_id     BIGINT NOT NULL COMMENT '用户 ID',
  name        VARCHAR(120) NOT NULL COMMENT '项目名称',
  description VARCHAR(800) NOT NULL DEFAULT '' COMMENT '项目说明',
  color       VARCHAR(16) NOT NULL DEFAULT '#1F6F5C' COMMENT '展示色',
  status      VARCHAR(16) NOT NULL DEFAULT 'active' COMMENT 'active / archived',
  created_at  DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at  DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_ai_project_user (user_id, updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 工作台项目';

CREATE TABLE IF NOT EXISTS hx_ai_topic (
  id            BIGINT NOT NULL AUTO_INCREMENT COMMENT '主题 ID',
  user_id       BIGINT NOT NULL COMMENT '用户 ID',
  project_id    BIGINT NULL COMMENT '所属项目（可空）',
  name          VARCHAR(160) NOT NULL COMMENT '主题名称',
  description   VARCHAR(1000) NOT NULL DEFAULT '' COMMENT '主题说明 / 背景',
  analysis_json JSON NULL COMMENT '主题级 AI 分析结果',
  analyzed_at   DATETIME(3) NULL COMMENT '最近分析时间',
  created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_ai_topic_user (user_id, updated_at),
  KEY idx_ai_topic_project (user_id, project_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 工作台主题（可持续追加内容）';

CREATE TABLE IF NOT EXISTS hx_ai_note (
  id            BIGINT NOT NULL AUTO_INCREMENT COMMENT '记录 ID',
  user_id       BIGINT NOT NULL COMMENT '用户 ID',
  project_id    BIGINT NULL COMMENT '所属项目（可空）',
  topic_id      BIGINT NULL COMMENT '所属主题（可空）',
  note_type     VARCHAR(24) NOT NULL DEFAULT 'daily_task' COMMENT 'daily_task 日常事务 / project_idea 项目想法 / item 事项 / file 文件资料',
  title         VARCHAR(200) NOT NULL DEFAULT '' COMMENT '标题',
  content       MEDIUMTEXT NOT NULL COMMENT '正文（语音转写文本 / 长文本 / 文件提取文本）',
  source        VARCHAR(16) NOT NULL DEFAULT 'text' COMMENT 'voice / text / file / system',
  file_name     VARCHAR(255) NOT NULL DEFAULT '' COMMENT '来源文件名（文件记录）',
  analysis_json JSON NULL COMMENT '记录级 AI 分析结果',
  analyzed_at   DATETIME(3) NULL COMMENT '最近分析时间',
  created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_ai_note_user (user_id, created_at),
  KEY idx_ai_note_topic (user_id, topic_id, created_at),
  KEY idx_ai_note_project (user_id, project_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 工作台记录（语音 / 事务 / 想法 / 文件）';
