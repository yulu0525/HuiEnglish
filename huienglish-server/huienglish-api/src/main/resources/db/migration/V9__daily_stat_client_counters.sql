-- 学习日报扩展客户端行为计数：与客户端 hx_daily_stat 同名列同步，供云端报表展示
ALTER TABLE hx_daily_stat
  ADD COLUMN word_click_count  INT NOT NULL DEFAULT 0 COMMENT '点击查词次数' AFTER duration_seconds,
  ADD COLUMN ai_example_count  INT NOT NULL DEFAULT 0 COMMENT 'AI 例句生成条数' AFTER word_click_count,
  ADD COLUMN ai_article_count  INT NOT NULL DEFAULT 0 COMMENT 'AI 文章生成篇数' AFTER ai_example_count,
  ADD COLUMN translate_count   INT NOT NULL DEFAULT 0 COMMENT '全文翻译次数' AFTER ai_article_count;
