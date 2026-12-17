-- 初始套餐（运营后台可再改）
INSERT INTO hx_quota_plan (plan_code, plan_name, daily_article_quota, monthly_token_quota, daily_speech_quota, max_tokens_per_request, is_enabled)
VALUES ('free', '免费版', 2, 300000, 10, 1200, 1),
       ('plus', '进阶版', 20, 3000000, 100, 2400, 1)
ON DUPLICATE KEY UPDATE plan_name = VALUES(plan_name);

-- 默认模型配置占位（未配置真实 Key 时保持禁用，由运营后台/启动参数写入）
INSERT INTO hx_ai_provider (provider_name, provider_type, base_url, model_name, key_cipher, temperature, max_tokens, is_stream, is_enabled, is_default)
SELECT '通义千问 qwen-plus', 'qwen', 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'qwen-plus', '', 0.80, 1200, 1, 0, 0
WHERE NOT EXISTS (SELECT 1 FROM hx_ai_provider);

INSERT INTO hx_ai_provider (provider_name, provider_type, base_url, model_name, key_cipher, temperature, max_tokens, is_stream, is_enabled, is_default)
SELECT 'DeepSeek Chat', 'deepseek', 'https://api.deepseek.com/v1', 'deepseek-chat', '', 0.80, 1200, 1, 0, 0
WHERE NOT EXISTS (SELECT 1 FROM hx_ai_provider WHERE provider_type = 'deepseek');
