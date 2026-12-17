-- 回填历史 AI 例句流水条数（旧版本每次调用默认生成 5 条，用于学习报表示例数统计）
UPDATE hx_ai_usage
SET item_count = 5
WHERE usage_scene = 'word_examples' AND is_ok = 1 AND item_count = 0;
