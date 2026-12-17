package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;
import java.util.List;

public final class ArticleDtos {

    private ArticleDtos() {
    }

    public record ArticleSummary(Long id, String title, String topic, String cefrLevel, int wordCount,
                                 int estimatedMinutes, String articleSource, String modelName,
                                 boolean pinned, boolean hidden, boolean hasTranslation,
                                 LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record ArticleDetail(Long id, String title, String topic, String cefrLevel, int wordCount,
                                int estimatedMinutes, List<String> paragraphs, List<String> translationParagraphs,
                                String articleSource, String modelName, boolean pinned, boolean hidden,
                                LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record UpdateArticleRequest(Boolean pinned, Boolean hidden,
                                       @Size(max = 255, message = "标题过长") String title) {
    }

    public record TranslateResponse(Long articleId, List<String> translationParagraphs, boolean cached,
                                    int promptTokens, int completionTokens) {
    }
}
