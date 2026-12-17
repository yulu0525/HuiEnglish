-- 文章管理增强：归属用户、主题、词数、置顶/隐藏与全文翻译缓存
ALTER TABLE hx_article
  ADD COLUMN user_id BIGINT NULL COMMENT '所属用户（NULL 表示内置/公共文章）' AFTER id,
  ADD COLUMN topic VARCHAR(255) NOT NULL DEFAULT '' COMMENT '生成主题' AFTER title,
  ADD COLUMN word_count INT NOT NULL DEFAULT 0 COMMENT '英文词数' AFTER estimated_minutes,
  ADD COLUMN pinned TINYINT(1) NOT NULL DEFAULT 0 COMMENT '置顶' AFTER cover_url,
  ADD COLUMN hidden TINYINT(1) NOT NULL DEFAULT 0 COMMENT '隐藏' AFTER pinned,
  ADD COLUMN translation_json JSON NULL COMMENT '全文中文翻译（段落数组）' AFTER content_json,
  ADD KEY idx_article_user_list (user_id, hidden, pinned, created_at);
