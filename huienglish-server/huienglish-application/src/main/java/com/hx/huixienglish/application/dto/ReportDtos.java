package com.hx.huixienglish.application.dto;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;

public final class ReportDtos {

    private ReportDtos() {
    }

    public record ReportResponse(String period, String periodKey, LocalDate startDate, LocalDate endDate,
                                 LocalDateTime generatedAt, Map<String, Object> payload) {
    }

    public record DailyPoint(LocalDate date, int newWordCount, int reviewWordCount, int correctWordCount,
                             int durationSeconds) {
    }

    public record Highlight(String type, String title, String detail) {
    }

    public record RecordSpeechScoreRequest(Long wordId, Double accuracyScore, Double fluencyScore,
                                           Double completenessScore, String audioUrl) {
    }

    public record SpeechScoreResponse(Long id, double overallScore, LocalDateTime createdAt) {
    }

    public record SpeechTokenResponse(String appKey, String accessToken, String expireAt, int remainingToday) {
    }

    public record ReportSummaryList(List<ReportResponse> reports) {
    }
}
