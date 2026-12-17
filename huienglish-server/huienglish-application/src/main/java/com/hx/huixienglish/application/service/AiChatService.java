package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.dto.AiDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.entity.Article;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class AiChatService {

    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final AppProperties properties;
    private final ArticleService articleService;

    public interface ChatSink {
        void onDelta(String delta);

        void onDone(DoneInfo info);

        void onError(int code, String message, Object data);
    }

    public record DoneInfo(String fullText, int promptTokens, int completionTokens, int durationMs,
                           Long providerId, String modelName, Long articleId) {
    }

    public record PreparedChat(Long userId, String requestId, String scene, AiProvider provider, LlmClient.LlmCall call,
                               String topic, String cefrLevel, Integer wordCount) {
    }

    /**
     * 流式生成前的同步校验：场景 → 模型 → 密钥 → 额度，任一步失败直接抛业务异常（控制器返回 JSON 错误）。
     */
    public PreparedChat prepare(Long userId, String requestId, AiDtos.AiStreamRequest req) {
        String scene = req.scene() == null ? "" : req.scene().trim();
        if (!PromptTemplates.supports(scene)) {
            throw new BusinessException(ErrorCode.AI_SCENE_INVALID);
        }
        AiProvider provider = selectProvider(req.providerId());
        if (provider == null) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED);
        }
        if (!Boolean.TRUE.equals(provider.getIsEnabled())) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_DISABLED);
        }
        String apiKey = decryptKey(provider);
        if (apiKey == null || apiKey.isBlank()) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED, "所选模型尚未配置 API Key");
        }

        // 额度校验：文章场景额外扣每日篇数
        if (PromptTemplates.SCENE_ARTICLE.equals(scene)) {
            quotaService.consumeArticle(userId);
        } else {
            quotaService.ensureTokenAvailable(userId);
        }

        double temperature = req.temperature() != null ? clamp(req.temperature(), 0.0, 2.0)
                : (provider.getTemperature() == null ? 0.7 : provider.getTemperature().doubleValue());
        int providerMax = provider.getMaxTokens() == null ? 1200 : provider.getMaxTokens();
        int maxTokens = Math.min(providerMax, quotaService.maxTokensPerRequest(userId));

        List<LlmClient.ChatMessage> messages = PromptTemplates.build(scene, req);
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                temperature, maxTokens, messages, properties.getAi().getTimeoutSeconds());
        return new PreparedChat(userId, requestId, scene, provider, call,
                req.topic(), req.cefrLevel(), req.wordCount());
    }

    /**
     * 执行流式生成，阻塞当前线程直到上游结束；由控制器放到线程池中调用。
     */
    public void execute(PreparedChat prepared, ChatSink sink) {
        AiProvider provider = prepared.provider();
        long start = System.currentTimeMillis();
        StringBuilder full = new StringBuilder();
        try {
            LlmClient.LlmResult result = llmClient.stream(prepared.call(), delta -> {
                full.append(delta);
                try {
                    sink.onDelta(delta);
                } catch (Exception ignored) {
                    // 客户端断开时忽略写入异常，仍继续统计用量
                }
            });
            int durationMs = (int) (System.currentTimeMillis() - start);
            long totalTokens = (long) result.promptTokens() + result.completionTokens();
            quotaService.settleTokens(prepared.userId(), totalTokens);
            recordUsage(prepared, result.promptTokens(), result.completionTokens(), durationMs, true, "");
            Long articleId = null;
            if (PromptTemplates.SCENE_ARTICLE.equals(prepared.scene())) {
                try {
                    Article saved = articleService.saveAiArticle(prepared.userId(), prepared.topic(),
                            prepared.cefrLevel(), prepared.wordCount(), full.toString(),
                            provider.getId(), provider.getModelName());
                    articleId = saved == null ? null : saved.getId();
                } catch (Exception e) {
                    log.error("save ai article failed userId={}", prepared.userId(), e);
                }
            }
            sink.onDone(new DoneInfo(full.toString(), result.promptTokens(), result.completionTokens(), durationMs,
                    provider.getId(), provider.getModelName(), articleId));
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(prepared, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            sink.onError(e.getCode(), e.getMessage(), e.getData());
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("ai stream failed providerId={} scene={}", provider.getId(), prepared.scene(), e);
            recordUsage(prepared, 0, 0, durationMs, false, "UPSTREAM_ERROR");
            sink.onError(ErrorCode.AI_UPSTREAM_FAILED.code(), ErrorCode.AI_UPSTREAM_FAILED.message(), null);
        }
    }

    public AiProvider selectProvider(Long providerId) {
        if (providerId != null) {
            return providerMapper.selectById(providerId);
        }
        List<AiProvider> list = providerMapper.selectList(new LambdaQueryWrapper<AiProvider>()
                .eq(AiProvider::getIsEnabled, true)
                .orderByDesc(AiProvider::getIsDefault)
                .orderByDesc(AiProvider::getId)
                .last("LIMIT 1"));
        return list.isEmpty() ? null : list.get(0);
    }

    public String decryptKey(AiProvider provider) {
        if (provider == null || provider.getKeyCipher() == null || provider.getKeyCipher().isBlank()) {
            return "";
        }
        try {
            return cipherProvider.decrypt(provider.getKeyCipher());
        } catch (Exception e) {
            log.warn("decrypt provider key failed providerId={}", provider.getId());
            return "";
        }
    }

    private void recordUsage(PreparedChat prepared, int promptTokens, int completionTokens, int durationMs,
                             boolean ok, String errorCode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(prepared.userId());
            usage.setProviderId(prepared.provider().getId());
            usage.setModelName(prepared.provider().getModelName());
            usage.setRequestId(prepared.requestId() == null ? "" : prepared.requestId());
            usage.setUsageScene(prepared.scene());
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record ai usage failed", e);
        }
    }

    private static double clamp(double v, double min, double max) {
        return Math.max(min, Math.min(max, v));
    }
}
