package com.hx.huixienglish.application.dto;

import java.util.List;
import java.util.Map;

public final class SyncDtos {

    private SyncDtos() {
    }

    public record PullResponse(String cursor, boolean hasMore, List<ChangeItem> changes) {
    }

    public record ChangeItem(String table, Map<String, Object> data) {
    }

    public record PushRequest(List<PushItem> changes) {
    }

    public record PushItem(String table, String op, Map<String, Object> data) {
    }

    public record PushResponse(List<PushResult> results) {
    }

    public record PushResult(int index, String table, String status, Long serverUpdatedAt, String message) {
    }
}
