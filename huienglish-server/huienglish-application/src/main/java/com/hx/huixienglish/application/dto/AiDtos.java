package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;
import java.util.List;

public final class AiDtos {

    private AiDtos() {
    }

    public record ArticleElements(String time, String place, String people, String event) {
    }

    public record AiStreamRequest(
            @NotBlank(message = "场景不能为空") String scene,
            String topic,
            String prompt,
            String cefrLevel,
            Integer wordCount,
            List<String> words,
            Double temperature,
            Long providerId,
            String articleScene,
            List<String> keywords,
            ArticleElements elements,
            String enhancedPrompt) {
    }

    public record AiQuotaStatusView(boolean allowed, int remainingArticleToday, long remainingTokensThisMonth,
                                    String reasonCode, String reasonMessage, LocalDateTime resetAt) {
    }

    public record ProviderView(Long id, String providerName, String providerType, String baseUrl, String modelName,
                               String keyMask, double temperature, int maxTokens, boolean isStream,
                               boolean isEnabled, boolean isDefault, LocalDateTime lastTestAt,
                               Boolean isLastTestPassed, LocalDateTime createdAt) {
    }

    public record CreateProviderRequest(
            @NotBlank(message = "名称不能为空") @Size(max = 64) String providerName,
            @NotBlank(message = "类型不能为空") @Size(max = 32) String providerType,
            @NotBlank(message = "Base URL 不能为空") String baseUrl,
            @NotBlank(message = "模型名不能为空") String modelName,
            @NotBlank(message = "API Key 不能为空") String apiKey,
            Double temperature, Integer maxTokens, Boolean isStream, Boolean isEnabled, Boolean isDefault) {
    }

    public record UpdateProviderRequest(
            String providerName, String baseUrl, String modelName, String apiKey,
            Double temperature, Integer maxTokens, Boolean isStream, Boolean isEnabled, Boolean isDefault) {
    }

    public record ProviderTestResponse(boolean ok, long durationMs, String message, String modelName) {
    }

    public record QuotaPlanView(Long id, String planCode, String planName, int dailyArticleQuota,
                                long monthlyTokenQuota, int dailySpeechQuota, int maxTokensPerRequest,
                                boolean isEnabled) {
    }

    public record UpdateQuotaPlanRequest(String planName, Integer dailyArticleQuota, Long monthlyTokenQuota,
                                         Integer dailySpeechQuota, Integer maxTokensPerRequest, Boolean isEnabled) {
    }

    public record SetUserQuotaRequest(Long userId, String phone, String planCode, Integer dailyArticleQuota,
                                      Long monthlyTokenQuota, Integer dailySpeechQuota) {
    }
}
