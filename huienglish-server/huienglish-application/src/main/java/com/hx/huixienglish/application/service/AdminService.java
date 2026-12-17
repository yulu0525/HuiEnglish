package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.dto.AiDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.QuotaPlan;
import com.hx.huixienglish.domain.entity.User;
import com.hx.huixienglish.domain.entity.UserQuota;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.QuotaPlanMapper;
import com.hx.huixienglish.domain.mapper.UserMapper;
import com.hx.huixienglish.domain.mapper.UserQuotaMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class AdminService {

    private final AiProviderMapper providerMapper;
    private final QuotaPlanMapper planMapper;
    private final UserQuotaMapper userQuotaMapper;
    private final UserMapper userMapper;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final QuotaService quotaService;
    private final AppProperties properties;

    // ------------------------------------------------------------------ 模型配置

    public List<AiDtos.ProviderView> listProviders() {
        List<AiProvider> list = providerMapper.selectList(new LambdaQueryWrapper<AiProvider>()
                .orderByDesc(AiProvider::getIsDefault).orderByAsc(AiProvider::getId));
        List<AiDtos.ProviderView> views = new ArrayList<>();
        for (AiProvider p : list) {
            views.add(toView(p));
        }
        return views;
    }

    @Transactional
    public AiDtos.ProviderView createProvider(AiDtos.CreateProviderRequest req) {
        String cipher = cipherProvider.encrypt(req.apiKey());
        AiProvider p = new AiProvider();
        p.setProviderName(req.providerName().trim());
        p.setProviderType(req.providerType().trim());
        p.setBaseUrl(trimTrailingSlash(req.baseUrl()));
        p.setModelName(req.modelName().trim());
        p.setKeyCipher(cipher);
        p.setTemperature(BigDecimal.valueOf(req.temperature() == null ? 0.8 : req.temperature()));
        p.setMaxTokens(req.maxTokens() == null ? 1200 : Math.max(64, Math.min(req.maxTokens(), 8000)));
        p.setIsStream(req.isStream() == null || req.isStream());
        p.setIsEnabled(req.isEnabled() == null || req.isEnabled());
        p.setIsDefault(Boolean.TRUE.equals(req.isDefault()));
        LocalDateTime now = LocalDateTime.now();
        p.setCreatedAt(now);
        p.setUpdatedAt(now);
        if (Boolean.TRUE.equals(p.getIsDefault())) {
            clearDefaultProvider(null);
        }
        providerMapper.insert(p);
        return toView(p);
    }

    @Transactional
    public AiDtos.ProviderView updateProvider(Long id, AiDtos.UpdateProviderRequest req) {
        AiProvider p = providerMapper.selectById(id);
        if (p == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "模型配置不存在");
        }
        if (req.providerName() != null && !req.providerName().isBlank()) {
            p.setProviderName(req.providerName().trim());
        }
        if (req.baseUrl() != null && !req.baseUrl().isBlank()) {
            p.setBaseUrl(trimTrailingSlash(req.baseUrl()));
        }
        if (req.modelName() != null && !req.modelName().isBlank()) {
            p.setModelName(req.modelName().trim());
        }
        if (req.apiKey() != null && !req.apiKey().isBlank()) {
            p.setKeyCipher(cipherProvider.encrypt(req.apiKey().trim()));
        }
        if (req.temperature() != null) {
            p.setTemperature(BigDecimal.valueOf(req.temperature()));
        }
        if (req.maxTokens() != null) {
            p.setMaxTokens(Math.max(64, Math.min(req.maxTokens(), 8000)));
        }
        if (req.isStream() != null) {
            p.setIsStream(req.isStream());
        }
        if (req.isEnabled() != null) {
            p.setIsEnabled(req.isEnabled());
        }
        if (req.isDefault() != null) {
            p.setIsDefault(req.isDefault());
            if (req.isDefault()) {
                clearDefaultProvider(id);
            }
        }
        p.setUpdatedAt(LocalDateTime.now());
        providerMapper.updateById(p);
        return toView(p);
    }

    @Transactional
    public AiDtos.ProviderView setDefaultProvider(Long id) {
        AiProvider p = providerMapper.selectById(id);
        if (p == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "模型配置不存在");
        }
        clearDefaultProvider(id);
        p.setIsDefault(true);
        p.setUpdatedAt(LocalDateTime.now());
        providerMapper.updateById(p);
        return toView(p);
    }

    public AiDtos.ProviderTestResponse testProvider(Long id) {
        AiProvider p = providerMapper.selectById(id);
        if (p == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "模型配置不存在");
        }
        String key;
        try {
            key = cipherProvider.decrypt(p.getKeyCipher());
        } catch (Exception e) {
            key = "";
        }
        LocalDateTime now = LocalDateTime.now();
        if (key == null || key.isBlank()) {
            p.setLastTestAt(now);
            p.setIsLastTestPassed(false);
            p.setUpdatedAt(now);
            providerMapper.updateById(p);
            return new AiDtos.ProviderTestResponse(false, 0, "尚未配置 API Key", p.getModelName());
        }
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmCall call = new LlmClient.LlmCall(p.getBaseUrl(), key, p.getModelName(), 0.0, 16,
                    List.of(new LlmClient.ChatMessage("user", "ping")), properties.getAi().getTimeoutSeconds());
            LlmClient.LlmResult result = llmClient.test(call);
            long ms = System.currentTimeMillis() - start;
            p.setLastTestAt(now);
            p.setIsLastTestPassed(true);
            p.setUpdatedAt(now);
            providerMapper.updateById(p);
            return new AiDtos.ProviderTestResponse(true, ms, "连接成功", p.getModelName());
        } catch (Exception e) {
            long ms = System.currentTimeMillis() - start;
            p.setLastTestAt(now);
            p.setIsLastTestPassed(false);
            p.setUpdatedAt(now);
            providerMapper.updateById(p);
            log.warn("provider test failed providerId={}", id, e);
            return new AiDtos.ProviderTestResponse(false, ms, "连接失败：" + safeMessage(e), p.getModelName());
        }
    }

    private void clearDefaultProvider(Long exceptId) {
        LambdaUpdateWrapper<AiProvider> wrapper = new LambdaUpdateWrapper<AiProvider>()
                .eq(AiProvider::getIsDefault, true)
                .set(AiProvider::getIsDefault, false)
                .set(AiProvider::getUpdatedAt, LocalDateTime.now());
        if (exceptId != null) {
            wrapper.ne(AiProvider::getId, exceptId);
        }
        providerMapper.update(null, wrapper);
    }

    // ------------------------------------------------------------------ 额度配置

    public List<AiDtos.QuotaPlanView> listPlans() {
        List<QuotaPlan> plans = planMapper.selectList(new LambdaQueryWrapper<QuotaPlan>().orderByAsc(QuotaPlan::getId));
        List<AiDtos.QuotaPlanView> views = new ArrayList<>();
        for (QuotaPlan plan : plans) {
            views.add(toPlanView(plan));
        }
        return views;
    }

    public AiDtos.QuotaPlanView updatePlan(Long id, AiDtos.UpdateQuotaPlanRequest req) {
        QuotaPlan plan = planMapper.selectById(id);
        if (plan == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "套餐不存在");
        }
        if (req.planName() != null && !req.planName().isBlank()) {
            plan.setPlanName(req.planName().trim());
        }
        if (req.dailyArticleQuota() != null) {
            plan.setDailyArticleQuota(Math.max(0, req.dailyArticleQuota()));
        }
        if (req.monthlyTokenQuota() != null) {
            plan.setMonthlyTokenQuota(Math.max(0L, req.monthlyTokenQuota()));
        }
        if (req.dailySpeechQuota() != null) {
            plan.setDailySpeechQuota(Math.max(0, req.dailySpeechQuota()));
        }
        if (req.maxTokensPerRequest() != null) {
            plan.setMaxTokensPerRequest(Math.max(64, Math.min(req.maxTokensPerRequest(), 8000)));
        }
        if (req.isEnabled() != null) {
            plan.setIsEnabled(req.isEnabled());
        }
        plan.setUpdatedAt(LocalDateTime.now());
        planMapper.updateById(plan);
        return toPlanView(plan);
    }

    /**
     * 按用户覆写额度：可切换套餐，也可单独调整三项上限。
     */
    @Transactional
    public UserQuota setUserQuota(AiDtos.SetUserQuotaRequest req) {
        User user = null;
        if (req.userId() != null) {
            user = userMapper.selectById(req.userId());
        } else if (req.phone() != null && !req.phone().isBlank()) {
            user = userMapper.selectOne(new LambdaQueryWrapper<User>().eq(User::getPhone, req.phone()));
        }
        if (user == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "用户不存在");
        }
        UserQuota quota = quotaService.getOrInit(user.getId());
        if (req.planCode() != null && !req.planCode().isBlank()) {
            QuotaPlan plan = quotaService.findPlan(req.planCode());
            if (plan == null) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "套餐不存在");
            }
            quota.setPlanCode(plan.getPlanCode());
            quota.setDailyArticleQuota(plan.getDailyArticleQuota());
            quota.setMonthlyTokenQuota(plan.getMonthlyTokenQuota());
            quota.setDailySpeechQuota(plan.getDailySpeechQuota());
        }
        if (req.dailyArticleQuota() != null) {
            quota.setDailyArticleQuota(Math.max(0, req.dailyArticleQuota()));
        }
        if (req.monthlyTokenQuota() != null) {
            quota.setMonthlyTokenQuota(Math.max(0L, req.monthlyTokenQuota()));
        }
        if (req.dailySpeechQuota() != null) {
            quota.setDailySpeechQuota(Math.max(0, req.dailySpeechQuota()));
        }
        quota.setUpdatedAt(LocalDateTime.now());
        userQuotaMapper.updateById(quota);
        return quota;
    }

    // ------------------------------------------------------------------ mapping

    private AiDtos.ProviderView toView(AiProvider p) {
        return new AiDtos.ProviderView(p.getId(), p.getProviderName(), p.getProviderType(), p.getBaseUrl(),
                p.getModelName(), maskKey(p.getKeyCipher()), p.getTemperature() == null ? 0.0 : p.getTemperature().doubleValue(),
                p.getMaxTokens() == null ? 1200 : p.getMaxTokens(), Boolean.TRUE.equals(p.getIsStream()),
                Boolean.TRUE.equals(p.getIsEnabled()), Boolean.TRUE.equals(p.getIsDefault()),
                p.getLastTestAt(), p.getIsLastTestPassed(), p.getCreatedAt());
    }

    private String maskKey(String cipher) {
        if (cipher == null || cipher.isBlank()) {
            return "";
        }
        try {
            String plain = cipherProvider.decrypt(cipher);
            if (plain.length() <= 8) {
                return "****";
            }
            return plain.substring(0, 3) + "****" + plain.substring(plain.length() - 4);
        } catch (Exception e) {
            return "****";
        }
    }

    private static AiDtos.QuotaPlanView toPlanView(QuotaPlan p) {
        return new AiDtos.QuotaPlanView(p.getId(), p.getPlanCode(), p.getPlanName(), p.getDailyArticleQuota(),
                p.getMonthlyTokenQuota(), p.getDailySpeechQuota(), p.getMaxTokensPerRequest(),
                Boolean.TRUE.equals(p.getIsEnabled()));
    }

    private static String trimTrailingSlash(String url) {
        String u = url.trim();
        while (u.endsWith("/")) {
            u = u.substring(0, u.length() - 1);
        }
        return u;
    }

    private static String safeMessage(Throwable e) {
        String msg = e.getMessage();
        if (msg == null || msg.isBlank()) {
            return e.getClass().getSimpleName();
        }
        return msg.length() > 120 ? msg.substring(0, 120) : msg;
    }
}
