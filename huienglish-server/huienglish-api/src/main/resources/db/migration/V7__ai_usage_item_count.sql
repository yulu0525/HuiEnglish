-- AI 用量流水增加生成内容数量，用于学习报表统计（如 AI 例句条数）
ALTER TABLE hx_ai_usage
  ADD COLUMN item_count INT NOT NULL DEFAULT 0 COMMENT '生成内容数量（如例句条数）' AFTER completion_tokens;
