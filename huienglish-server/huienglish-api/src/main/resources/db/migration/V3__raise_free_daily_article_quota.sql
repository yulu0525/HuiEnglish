-- 免费版每日 AI 文章额度由 2 篇调整为 10 篇（同步已有用户额度行）
UPDATE hx_quota_plan SET daily_article_quota = 10 WHERE plan_code = 'free';
UPDATE hx_user_quota SET daily_article_quota = 10 WHERE plan_code = 'free';
