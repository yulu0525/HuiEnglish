-- 会议录音与转写总结：人员库、会议、说话人识别、时间戳发言片段、说话人特征样本
-- 说明：音频文件本体存放在阿里云 OSS，数据库只保存对象定位信息（bucket / endpoint / key）。

CREATE TABLE IF NOT EXISTS hx_meeting_person (
  id             BIGINT       NOT NULL AUTO_INCREMENT COMMENT '人员 ID',
  user_id        BIGINT       NOT NULL COMMENT '用户 ID',
  person_name    VARCHAR(80)  NOT NULL COMMENT '姓名',
  alias_name     VARCHAR(120) NOT NULL DEFAULT '' COMMENT '别名 / 称呼（逗号分隔）',
  notes          VARCHAR(500) NOT NULL DEFAULT '' COMMENT '备注（部门、职责、识别提示等）',
  color          VARCHAR(16)  NOT NULL DEFAULT '#1F6F5C' COMMENT '展示色',
  sample_count   INT          NOT NULL DEFAULT 0 COMMENT '已保存的说话人特征样本数',
  created_at     DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at     DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_meeting_person_user (user_id, updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='会议人员库（姓名 / 别名 / 备注 / 声纹特征）';

CREATE TABLE IF NOT EXISTS hx_meeting (
  id                 BIGINT       NOT NULL AUTO_INCREMENT COMMENT '会议 ID',
  user_id            BIGINT       NOT NULL COMMENT '用户 ID',
  title              VARCHAR(160) NOT NULL DEFAULT '' COMMENT '会议标题',
  source_type        VARCHAR(16)  NOT NULL DEFAULT 'upload' COMMENT 'record 录制 / upload 上传',
  status             VARCHAR(24)  NOT NULL DEFAULT 'stored' COMMENT 'stored / transcribing / transcribed / summarizing / completed / failed',
  file_name          VARCHAR(255) NOT NULL DEFAULT '' COMMENT '原始音频文件名',
  file_size          BIGINT       NOT NULL DEFAULT 0 COMMENT '音频字节数',
  content_type       VARCHAR(100) NOT NULL DEFAULT '' COMMENT '音频 MIME',
  duration_ms        BIGINT       NOT NULL DEFAULT 0 COMMENT '音频时长（毫秒）',
  storage_provider   VARCHAR(16)  NOT NULL DEFAULT 'oss' COMMENT 'oss / local',
  oss_bucket         VARCHAR(100) NOT NULL DEFAULT '' COMMENT 'OSS Bucket',
  oss_endpoint       VARCHAR(200) NOT NULL DEFAULT '' COMMENT 'OSS Endpoint',
  oss_key            VARCHAR(400) NOT NULL DEFAULT '' COMMENT 'OSS 对象 Key',
  asr_provider       VARCHAR(32)  NOT NULL DEFAULT '' COMMENT '转写提供方',
  asr_task_id        VARCHAR(128) NOT NULL DEFAULT '' COMMENT '转写任务 ID',
  expected_speakers  INT          NOT NULL DEFAULT 0 COMMENT '预期说话人数（0=自动判断）',
  speaker_count      INT          NOT NULL DEFAULT 0 COMMENT '识别出的说话人数',
  segment_count      INT          NOT NULL DEFAULT 0 COMMENT '发言片段数',
  transcript_version INT          NOT NULL DEFAULT 1 COMMENT '转写版本（重试递增）',
  error_message      VARCHAR(600) NOT NULL DEFAULT '' COMMENT '最近一次失败原因',
  summary_status     VARCHAR(20)  NOT NULL DEFAULT 'none' COMMENT 'none / generating / completed / failed',
  summary_error      VARCHAR(500) NOT NULL DEFAULT '' COMMENT '总结生成失败原因',
  summary_json       JSON         NULL COMMENT '会议总结 JSON',
  summarized_at      DATETIME(3)  NULL COMMENT '最近生成总结时间',
  transcribed_at     DATETIME(3)  NULL COMMENT '最近转写完成时间',
  created_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at         DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_meeting_user (user_id, created_at),
  KEY idx_meeting_status (status, updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='会议录音与转写任务';

CREATE TABLE IF NOT EXISTS hx_meeting_speaker (
  id                    BIGINT       NOT NULL AUTO_INCREMENT COMMENT '会议内说话人 ID',
  meeting_id            BIGINT       NOT NULL COMMENT '会议 ID',
  user_id               BIGINT       NOT NULL COMMENT '用户 ID',
  diarized_key          VARCHAR(32)  NOT NULL COMMENT '转写服务返回的说话人标识（归一化为 S0/S1...）',
  auto_label            VARCHAR(80)  NOT NULL DEFAULT '' COMMENT '默认显示名（如 说话人 1）',
  display_label         VARCHAR(80)  NOT NULL DEFAULT '' COMMENT '当前显示名（姓名或默认名）',
  person_id             BIGINT       NULL COMMENT '已关联的人员 ID',
  recognition_status    VARCHAR(16)  NOT NULL DEFAULT 'unassigned' COMMENT 'auto 自动确认 / pending 待确认 / manual 人工确认 / unassigned 未识别',
  confidence_bp         INT          NOT NULL DEFAULT 0 COMMENT '匹配置信度（万分比 0-10000）',
  candidate_person_id   BIGINT       NULL COMMENT '候选人员 ID',
  candidate_label       VARCHAR(80)  NOT NULL DEFAULT '' COMMENT '候选人员姓名',
  candidate_score_bp    INT          NOT NULL DEFAULT 0 COMMENT '候选相似度（万分比）',
  candidates_json       JSON         NULL COMMENT 'Top 候选列表 [{personId,name,alias,score}]',
  feature_json          JSON         NULL COMMENT '该说话人在本次会议中的声学特征向量',
  feature_status        VARCHAR(16)  NOT NULL DEFAULT 'none' COMMENT 'ok / low / none',
  feature_reason        VARCHAR(200) NOT NULL DEFAULT '' COMMENT '特征提取失败 / 质量不足原因',
  feature_duration_ms   BIGINT       NOT NULL DEFAULT 0 COMMENT '参与特征提取的有效语音时长',
  segment_count         INT          NOT NULL DEFAULT 0 COMMENT '发言片段数',
  created_at            DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at            DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uk_meeting_speaker_key (meeting_id, diarized_key),
  KEY idx_meeting_speaker_user (user_id, meeting_id),
  KEY idx_meeting_speaker_person (user_id, person_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='会议内说话人及姓名识别结果';

CREATE TABLE IF NOT EXISTS hx_meeting_segment (
  id                 BIGINT        NOT NULL AUTO_INCREMENT COMMENT '发言片段 ID',
  meeting_id         BIGINT        NOT NULL COMMENT '会议 ID',
  user_id            BIGINT        NOT NULL COMMENT '用户 ID',
  speaker_id         BIGINT        NOT NULL COMMENT '所属会议内说话人 ID',
  segment_seq        INT           NOT NULL DEFAULT 0 COMMENT '时间顺序号（从 1 开始）',
  begin_ms           INT           NOT NULL DEFAULT 0 COMMENT '开始时间（毫秒）',
  end_ms             INT           NOT NULL DEFAULT 0 COMMENT '结束时间（毫秒）',
  segment_text       VARCHAR(4000) NOT NULL COMMENT '发言原文',
  manual_note        VARCHAR(1000) NOT NULL DEFAULT '' COMMENT '人工备注',
  text_edited        TINYINT(1)    NOT NULL DEFAULT 0 COMMENT '原文是否被人工校正',
  asr_speaker_key    VARCHAR(32)   NOT NULL DEFAULT '' COMMENT '转写服务原始说话人标识（便于人工移动后追溯）',
  created_at         DATETIME(3)   NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at         DATETIME(3)   NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_meeting_segment_meeting (meeting_id, begin_ms, segment_seq),
  KEY idx_meeting_segment_speaker (speaker_id, begin_ms),
  KEY idx_meeting_segment_user (user_id, meeting_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='会议带时间戳发言片段';

CREATE TABLE IF NOT EXISTS hx_meeting_feature (
  id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '特征样本 ID',
  user_id           BIGINT       NOT NULL COMMENT '用户 ID',
  person_id         BIGINT       NOT NULL COMMENT '关联人员 ID',
  meeting_id        BIGINT       NOT NULL COMMENT '来源会议 ID',
  meeting_speaker_id BIGINT      NOT NULL COMMENT '来源会议内说话人 ID',
  feature_version   INT          NOT NULL DEFAULT 1 COMMENT '特征算法版本',
  feature_dim       INT          NOT NULL DEFAULT 0 COMMENT '向量维度',
  vector_json       JSON         NOT NULL COMMENT 'L2 归一化特征向量',
  duration_ms       BIGINT       NOT NULL DEFAULT 0 COMMENT '样本有效语音时长（毫秒）',
  quality           VARCHAR(16)  NOT NULL DEFAULT 'ok' COMMENT 'ok / low',
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uk_meeting_feature_speaker (meeting_speaker_id),
  KEY idx_meeting_feature_person (user_id, person_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='人员说话人特征样本（用于后续录音自动识别，可人工校正）';
