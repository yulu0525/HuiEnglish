package com.hx.huixienglish.application.dto;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.Size;

import java.util.List;

public final class QuizDtos {

    private QuizDtos() {
    }

    /** 单词测评逐题上报：作答结果、掌握标记与生词本处理情况 */
    public record QuizItemRequest(
            Integer seq,
            Long wordId,
            @Size(max = 16, message = "题型过长") String mode,
            @Size(max = 300, message = "题干过长") String stem,
            @Size(max = 500, message = "选项文本过长") String selectedLabel,
            Boolean correct,
            @Size(max = 16, message = "标记过长") String mark,
            Boolean addedNew,
            Boolean existedInVocab,
            Boolean addFailed,
            Long answeredAt) {
    }

    public record SaveSessionRequest(
            @NotBlank(message = "clientUuid 不能为空") @Size(max = 64, message = "clientUuid 过长") String clientUuid,
            Integer batchSize,
            Long startedAt,
            Long finishedAt,
            @NotEmpty(message = "测评明细不能为空") @Size(max = 200, message = "单批测评明细不能超过 200 题")
            List<@Valid QuizItemRequest> items) {
    }

    public record QuizItemView(
            int seq,
            Long wordId,
            String mode,
            String stem,
            String selectedLabel,
            boolean correct,
            String mark,
            boolean addedNew,
            boolean existedInVocab,
            boolean addFailed,
            Long answeredAt) {
    }

    public record QuizSessionView(
            Long id,
            String clientUuid,
            int batchSize,
            int questionCount,
            int correctCount,
            double correctRate,
            int masteredCount,
            int fuzzyCount,
            int forgotCount,
            int addedNewCount,
            int existedCount,
            int addFailedCount,
            Long startedAt,
            Long finishedAt,
            long createdAt,
            List<QuizItemView> items) {
    }
}
