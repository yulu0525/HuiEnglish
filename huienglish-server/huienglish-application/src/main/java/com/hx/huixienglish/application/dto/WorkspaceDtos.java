package com.hx.huixienglish.application.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;
import java.util.List;

/**
 * AI 语音工作台：项目 / 主题 / 记录 / 文件分析 / 导出相关 DTO。
 */
public final class WorkspaceDtos {

    private WorkspaceDtos() {
    }

    public record ProjectRequest(
            @NotBlank(message = "项目名称不能为空") @Size(max = 120, message = "项目名称不能超过 120 字") String name,
            @Size(max = 800, message = "项目说明不能超过 800 字") String description,
            @Size(max = 16, message = "颜色值不合法") String color) {
    }

    public record ProjectUpdateRequest(
            @Size(max = 120, message = "项目名称不能超过 120 字") String name,
            @Size(max = 800, message = "项目说明不能超过 800 字") String description,
            @Size(max = 16, message = "颜色值不合法") String color,
            @Size(max = 16) String status) {
    }

    public record ProjectView(
            Long id,
            String name,
            String description,
            String color,
            String status,
            int topicCount,
            int noteCount,
            LocalDateTime createdAt,
            LocalDateTime updatedAt) {
    }

    public record TopicRequest(
            @NotBlank(message = "主题名称不能为空") @Size(max = 160, message = "主题名称不能超过 160 字") String name,
            @Size(max = 1000, message = "主题说明不能超过 1000 字") String description,
            Long projectId) {
    }

    public record TopicUpdateRequest(
            @Size(max = 160, message = "主题名称不能超过 160 字") String name,
            @Size(max = 1000, message = "主题说明不能超过 1000 字") String description,
            Long projectId) {
    }

    public record TopicView(
            Long id,
            String name,
            String description,
            Long projectId,
            String projectName,
            int noteCount,
            AnalysisView analysis,
            LocalDateTime analyzedAt,
            LocalDateTime createdAt,
            LocalDateTime updatedAt) {
    }

    public record TopicDetailView(TopicView topic, List<NoteView> notes) {
    }

    public record NoteRequest(
            @NotBlank(message = "记录内容不能为空")
            @Size(max = 60000, message = "单条记录不能超过 60000 字符") String content,
            String noteType,
            Long projectId,
            Long topicId,
            @Size(max = 200, message = "标题不能超过 200 字") String title,
            String source,
            @Size(max = 255, message = "文件名过长") String fileName,
            Boolean analyze) {
    }

    public record NoteUpdateRequest(
            @Size(max = 60000, message = "单条记录不能超过 60000 字符") String content,
            @Size(max = 200, message = "标题不能超过 200 字") String title,
            String noteType,
            Long projectId,
            Long topicId) {
    }

    public record AppendRequest(
            @NotBlank(message = "追加内容不能为空")
            @Size(max = 60000, message = "单次追加不能超过 60000 字符") String content,
            @Size(max = 200, message = "标题不能超过 200 字") String title,
            String source,
            Boolean analyze) {
    }

    public record AnalyzeRequest(String mode) {
    }

    public record FileAnalyzeRequest(
            @NotBlank(message = "缺少文件名") @Size(max = 255, message = "文件名过长") String fileName,
            @NotBlank(message = "缺少文件内容") String contentBase64,
            Long projectId,
            Long topicId,
            String noteType,
            String mode) {
    }

    public record ActionItem(String action, String priority, String dueHint, String rationale) {
    }

    public record AnalysisView(
            String mode,
            String summary,
            List<String> keyPoints,
            List<String> highlights,
            String enhancement,
            List<String> inferences,
            String conclusion,
            List<ActionItem> actionPlan,
            boolean aiGenerated) {
    }

    public record NoteView(
            Long id,
            String noteType,
            String title,
            String content,
            String source,
            String fileName,
            Long projectId,
            Long topicId,
            String projectName,
            String topicName,
            AnalysisView analysis,
            LocalDateTime analyzedAt,
            LocalDateTime createdAt,
            LocalDateTime updatedAt) {
    }

    public record OverviewResponse(List<ProjectView> projects, List<TopicView> topics, List<NoteView> notes) {
    }

    public record AppendResponse(NoteView note, TopicView topic) {
    }

    public record AnalyzeResponse(AnalysisView analysis, NoteView note, TopicView topic) {
    }
}
