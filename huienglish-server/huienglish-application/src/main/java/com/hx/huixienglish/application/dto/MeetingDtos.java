package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 会议录音、转写、说话人标注与总结相关 DTO。
 */
public final class MeetingDtos {

    private MeetingDtos() {
    }

    // ------------------------------------------------------------ 人员库

    public record PersonRequest(
            @NotBlank(message = "姓名不能为空") @Size(max = 80, message = "姓名不能超过 80 字") String name,
            @Size(max = 120, message = "别名不能超过 120 字") String alias,
            @Size(max = 500, message = "备注不能超过 500 字") String notes,
            @Size(max = 16, message = "颜色值不合法") String color) {
    }

    public record PersonUpdateRequest(
            @Size(max = 80, message = "姓名不能超过 80 字") String name,
            @Size(max = 120, message = "别名不能超过 120 字") String alias,
            @Size(max = 500, message = "备注不能超过 500 字") String notes,
            @Size(max = 16, message = "颜色值不合法") String color) {
    }

    public record PersonView(
            Long id,
            String name,
            String alias,
            String notes,
            String color,
            int sampleCount,
            int meetingCount,
            LocalDateTime createdAt,
            LocalDateTime updatedAt) {
    }

    // ------------------------------------------------------------ 会议

    public record MeetingView(
            Long id,
            String title,
            String source,
            String status,
            String fileName,
            long fileSize,
            String contentType,
            long durationMs,
            String storageProvider,
            String bucket,
            String objectKey,
            String asrProvider,
            int expectedSpeakers,
            int speakerCount,
            int segmentCount,
            int transcriptVersion,
            String errorMessage,
            String summaryStatus,
            String summaryError,
            LocalDateTime summarizedAt,
            LocalDateTime transcribedAt,
            LocalDateTime createdAt,
            LocalDateTime updatedAt) {
    }

    public record MeetingListItem(
            Long id,
            String title,
            String source,
            String status,
            String fileName,
            long fileSize,
            long durationMs,
            int speakerCount,
            int segmentCount,
            int pendingSpeakerCount,
            String summaryStatus,
            String errorMessage,
            LocalDateTime createdAt,
            LocalDateTime transcribedAt,
            LocalDateTime updatedAt) {
    }

    public record SpeakerCandidate(
            Long personId,
            String name,
            String alias,
            double score) {
    }

    public record SpeakerView(
            Long id,
            String speakerKey,
            String autoLabel,
            String displayName,
            Long personId,
            String personAlias,
            String personNotes,
            String personColor,
            String recognitionStatus,
            double confidence,
            Long candidatePersonId,
            String candidateName,
            String candidateAlias,
            double candidateScore,
            List<SpeakerCandidate> candidates,
            String featureStatus,
            String featureReason,
            long featureDurationMs,
            int segmentCount) {
    }

    public record SegmentView(
            Long id,
            Long speakerId,
            String speakerName,
            String speakerAlias,
            String speakerColor,
            String recognitionStatus,
            int seq,
            int beginMs,
            int endMs,
            String beginLabel,
            String endLabel,
            String text,
            String note,
            boolean textEdited) {
    }

    public record SpeakerGroupView(
            Long speakerId,
            String speakerName,
            String speakerAlias,
            String speakerColor,
            String recognitionStatus,
            boolean pending,
            int segmentCount,
            long totalDurationMs,
            List<SegmentView> segments) {
    }

    public record ActionItem(
            String action,
            String owner,
            String dueHint,
            String priority,
            String rationale) {
    }

    public record SpeakerViewpoint(
            String speakerName,
            String standpoint,
            List<String> keyPoints) {
    }

    public record MeetingSummaryView(
            String summary,
            List<String> keyPoints,
            List<String> decisions,
            List<ActionItem> actionItems,
            List<SpeakerViewpoint> speakerViewpoints,
            List<String> openQuestions,
            List<String> risks,
            boolean aiGenerated,
            String note,
            LocalDateTime generatedAt) {
    }

    public record MeetingDetail(
            MeetingView meeting,
            List<SpeakerView> speakers,
            List<SegmentView> segments,
            List<SpeakerGroupView> speakerGroups,
            MeetingSummaryView summary,
            int pendingSpeakerCount,
            List<PersonView> persons,
            String audioUrl,
            int audioUrlExpiresInSeconds) {
    }

    // ------------------------------------------------------------ 人工标注与校正

    public record SpeakerAssignRequest(
            Long personId,
            @Size(max = 80, message = "显示名不能超过 80 字") String displayName,
            @Size(max = 80, message = "姓名不能超过 80 字") String newPersonName,
            @Size(max = 120, message = "别名不能超过 120 字") String alias,
            @Size(max = 500, message = "备注不能超过 500 字") String notes,
            Boolean rejectCandidate) {
    }

    public record SpeakerMergeRequest(
            @NotNull(message = "缺少被合并的说话人") Long fromSpeakerId,
            @NotNull(message = "缺少合并目标说话人") Long toSpeakerId) {
    }

    public record SegmentUpdateRequest(
            @Size(max = 4000, message = "发言原文不能超过 4000 字") String text,
            @Size(max = 1000, message = "备注不能超过 1000 字") String note,
            Long speakerId) {
    }

    public record MeetingTitleRequest(
            @NotBlank(message = "标题不能为空") @Size(max = 160, message = "标题不能超过 160 字") String title) {
    }

    public record MeetingAudioUrl(
            String url,
            int expiresInSeconds,
            String fileName) {
    }
}
