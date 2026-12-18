package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.util.List;

public final class PracticeDtos {

    private PracticeDtos() {
    }

    /**
     * AI 造句批改请求：word 为目标词，sentence 为用户写的英文句子；gloss / sceneKey 只作批改上下文。
     */
    public record EvaluateRequest(
            @NotBlank(message = "目标词不能为空") @Size(max = 64, message = "目标词过长") String word,
            @Size(max = 120, message = "释义过长") String gloss,
            @Size(max = 64, message = "场景标识过长") String sceneKey,
            @NotBlank(message = "请先写一个英文句子") @Size(max = 500, message = "句子不能超过 500 个字符") String sentence) {
    }

    public record Issue(String type, String span, String suggestion, String note) {
    }

    public record EvaluateResponse(Long recordId, boolean usedWord, boolean intentOk, int score, boolean passed,
                                   String betterVersion, String comment, List<Issue> issues) {
    }
}
