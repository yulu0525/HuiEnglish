package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.application.dto.UserDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.QuotaPlan;
import com.hx.huixienglish.domain.entity.UserQuota;
import com.hx.huixienglish.domain.mapper.QuotaPlanMapper;
import com.hx.huixienglish.domain.mapper.UserQuotaMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.util.LinkedHashMap;
import java.util.Map;

@Service
@RequiredArgsConstructor
public class QuotaService {

    private final UserQuotaMapper userQuotaMapper;
    private final QuotaPlanMapper quotaPlanMapper;

    public UserQuota getOrInit(Long userId) {
        return getOrInit(userId, "free");
    }

    public UserQuota getOrInit(Long userId, String planCode) {
        UserQuota quota = userQuotaMapper.selectOne(new LambdaQueryWrapper<UserQuota>()
                .eq(UserQuota::getUserId, userId));
        if (quota != null) {
            return quota;
        }
        QuotaPlan plan = findPlan(planCode);
        LocalDate today = LocalDate.now();
        quota = new UserQuota();
        quota.setUserId(userId);
        quota.setPlanCode(plan == null ? "free" : plan.getPlanCode());
        quota.setMonthlyTokenQuota(plan == null ? 300000L : plan.getMonthlyTokenQuota());
        quota.setMonthlyTokenUsed(0L);
        quota.setQuotaMonth(YearMonth.from(today).toString());
        quota.setDailyArticleQuota(plan == null ? 10 : plan.getDailyArticleQuota());
        quota.setDailyArticleUsed(0);
        quota.setDailySpeechQuota(plan == null ? 10 : plan.getDailySpeechQuota());
        quota.setDailySpeechUsed(0);
        quota.setQuotaDate(today);
        quota.setCreatedAt(LocalDateTime.now());
        quota.setUpdatedAt(LocalDateTime.now());
        userQuotaMapper.insert(quota);
        return quota;
    }

    public QuotaPlan findPlan(String planCode) {
        return quotaPlanMapper.selectOne(new LambdaQueryWrapper<QuotaPlan>()
                .eq(QuotaPlan::getPlanCode, planCode));
    }

    /** 跨天 / 跨月自动重置周期用量 */
    private UserQuota rollover(UserQuota quota) {
        LocalDate today = LocalDate.now();
        String month = YearMonth.from(today).toString();
        boolean changed = false;
        QuotaPlan plan = findPlan(quota.getPlanCode());
        if (!month.equals(quota.getQuotaMonth())) {
            quota.setQuotaMonth(month);
            quota.setMonthlyTokenUsed(0L);
            if (plan != null) {
                quota.setMonthlyTokenQuota(plan.getMonthlyTokenQuota());
            }
            changed = true;
        }
        if (!today.equals(quota.getQuotaDate())) {
            quota.setQuotaDate(today);
            quota.setDailyArticleUsed(0);
            quota.setDailySpeechUsed(0);
            if (plan != null) {
                quota.setDailyArticleQuota(plan.getDailyArticleQuota());
                quota.setDailySpeechQuota(plan.getDailySpeechQuota());
            }
            changed = true;
        }
        if (changed) {
            quota.setUpdatedAt(LocalDateTime.now());
            userQuotaMapper.updateById(quota);
        }
        return quota;
    }

    public void consumeArticle(Long userId) {
        UserQuota quota = rollover(getOrInit(userId));
        LocalDateTime resetAt = nextMidnight();
        if (quota.getMonthlyTokenQuota() <= quota.getMonthlyTokenUsed()) {
            throw new BusinessException(ErrorCode.AI_TOKEN_QUOTA_EXCEEDED, ErrorCode.AI_TOKEN_QUOTA_EXCEEDED.message(),
                    resetPayload(quota));
        }
        int rows = userQuotaMapper.consumeArticle(userId, LocalDate.now());
        if (rows == 0) {
            throw new BusinessException(ErrorCode.AI_ARTICLE_QUOTA_EXCEEDED, ErrorCode.AI_ARTICLE_QUOTA_EXCEEDED.message(),
                    resetPayload(quota));
        }
    }

    public void ensureTokenAvailable(Long userId) {
        UserQuota quota = rollover(getOrInit(userId));
        if (quota.getMonthlyTokenQuota() <= quota.getMonthlyTokenUsed()) {
            throw new BusinessException(ErrorCode.AI_TOKEN_QUOTA_EXCEEDED, ErrorCode.AI_TOKEN_QUOTA_EXCEEDED.message(),
                    resetPayload(quota));
        }
    }

    public void consumeSpeech(Long userId) {
        UserQuota quota = rollover(getOrInit(userId));
        int rows = userQuotaMapper.consumeSpeech(userId, LocalDate.now());
        if (rows == 0) {
            throw new BusinessException(ErrorCode.SPEECH_QUOTA_EXCEEDED, ErrorCode.SPEECH_QUOTA_EXCEEDED.message(),
                    resetPayload(quota));
        }
    }

    /** 生成结束后按实际 token 结算（允许最后一次略微超出，不阻断已生成内容） */
    public void settleTokens(Long userId, long tokens) {
        if (tokens <= 0) {
            return;
        }
        rollover(getOrInit(userId));
        userQuotaMapper.consumeTokens(userId, YearMonth.from(LocalDate.now()).toString(), tokens);
    }

    public int maxTokensPerRequest(Long userId) {
        UserQuota quota = getOrInit(userId);
        QuotaPlan plan = findPlan(quota.getPlanCode());
        return plan == null ? 1200 : plan.getMaxTokensPerRequest();
    }

    public UserDtos.QuotaView view(Long userId) {
        UserQuota quota = rollover(getOrInit(userId));
        return new UserDtos.QuotaView(quota.getPlanCode(), quota.getDailyArticleQuota(), quota.getDailyArticleUsed(),
                quota.getDailySpeechQuota(), quota.getDailySpeechUsed(), quota.getMonthlyTokenQuota(),
                quota.getMonthlyTokenUsed(), quota.getQuotaDate(), quota.getQuotaMonth(), nextMidnight());
    }

    public UserQuota applyPlan(Long userId, QuotaPlan plan) {
        UserQuota quota = getOrInit(userId);
        quota.setPlanCode(plan.getPlanCode());
        quota.setDailyArticleQuota(plan.getDailyArticleQuota());
        quota.setMonthlyTokenQuota(plan.getMonthlyTokenQuota());
        quota.setDailySpeechQuota(plan.getDailySpeechQuota());
        quota.setUpdatedAt(LocalDateTime.now());
        userQuotaMapper.updateById(quota);
        return quota;
    }

    private Map<String, Object> resetPayload(UserQuota quota) {
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("planCode", quota.getPlanCode());
        data.put("resetAt", nextMidnight());
        data.put("quotaDate", quota.getQuotaDate());
        data.put("quotaMonth", quota.getQuotaMonth());
        return data;
    }

    public static LocalDateTime nextMidnight() {
        return LocalDate.now().plusDays(1).atStartOfDay();
    }
}
