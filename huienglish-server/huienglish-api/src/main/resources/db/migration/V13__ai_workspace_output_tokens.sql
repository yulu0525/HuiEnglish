-- 工作台深度分析输出结构化 JSON（摘要/关键点/增强/推理/结论/行动方案），提高默认最大输出 token
UPDATE hx_ai_provider
SET max_tokens = 4096
WHERE max_tokens IS NULL OR max_tokens < 4096;
