package com.hx.huixienglish.application.dto;

import java.util.List;

public final class TipDtos {

    private TipDtos() {
    }

    public record TipExample(String en, String zh) {
    }

    public record TipDrill(String question, List<String> options, int answerIndex, String explain) {
    }

    public record TipItem(Long id, String domain, String domainLabel, String level, String title, String principle,
                          String wrong, String right, String explanation, List<TipExample> examples, TipDrill drill,
                          String sceneKey, boolean read, boolean mastered) {
    }

    public record TipListResponse(List<TipItem> items, Long nextCursor, boolean hasMore) {
    }

    public record TipDailyResponse(String date, TipItem item) {
    }

    public record TipReadResponse(Long tipId, boolean firstRead, int readCount, boolean mastered) {
    }

    public record TipDrillRequest(Integer selectedIndex) {
    }

    public record TipDrillResponse(Long tipId, boolean correct, int answerIndex, String explain, boolean mastered) {
    }
}
