package com.hx.huixienglish.api.controller;

import com.hx.huixienglish.api.security.CurrentUser;
import com.hx.huixienglish.application.dto.WorkspaceDtos;
import com.hx.huixienglish.application.service.WorkspaceExportService;
import com.hx.huixienglish.application.service.WorkspaceService;
import com.hx.huixienglish.application.support.ApiResponse;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * AI 语音工作台：项目 / 主题 / 记录 / 文件分析 / 导出。
 * 所有接口需登录（沿用 JWT 鉴权），数据按 userId 隔离。
 */
@RestController
@RequestMapping("/api/v1/ai-workspace")
@RequiredArgsConstructor
public class WorkspaceController {

    private final WorkspaceService workspaceService;

    // ------------------------------------------------------------ 概览

    @GetMapping("/overview")
    public ApiResponse<WorkspaceDtos.OverviewResponse> overview() {
        return ApiResponse.ok(workspaceService.overview(CurrentUser.userId()));
    }

    // ------------------------------------------------------------ 项目

    @PostMapping("/projects")
    public ApiResponse<WorkspaceDtos.ProjectView> createProject(
            @Valid @RequestBody WorkspaceDtos.ProjectRequest req) {
        return ApiResponse.ok(workspaceService.createProject(CurrentUser.userId(), req));
    }

    @PatchMapping("/projects/{id}")
    public ApiResponse<WorkspaceDtos.ProjectView> updateProject(@PathVariable Long id,
            @Valid @RequestBody WorkspaceDtos.ProjectUpdateRequest req) {
        return ApiResponse.ok(workspaceService.updateProject(CurrentUser.userId(), id, req));
    }

    @DeleteMapping("/projects/{id}")
    public ApiResponse<Void> deleteProject(@PathVariable Long id) {
        workspaceService.deleteProject(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }

    // ------------------------------------------------------------ 主题

    @PostMapping("/topics")
    public ApiResponse<WorkspaceDtos.TopicView> createTopic(@Valid @RequestBody WorkspaceDtos.TopicRequest req) {
        return ApiResponse.ok(workspaceService.createTopic(CurrentUser.userId(), req));
    }

    @GetMapping("/topics/{id}")
    public ApiResponse<WorkspaceDtos.TopicDetailView> getTopic(@PathVariable Long id) {
        return ApiResponse.ok(workspaceService.getTopicDetail(CurrentUser.userId(), id));
    }

    @PatchMapping("/topics/{id}")
    public ApiResponse<WorkspaceDtos.TopicView> updateTopic(@PathVariable Long id,
            @Valid @RequestBody WorkspaceDtos.TopicUpdateRequest req) {
        return ApiResponse.ok(workspaceService.updateTopic(CurrentUser.userId(), id, req));
    }

    @DeleteMapping("/topics/{id}")
    public ApiResponse<Void> deleteTopic(@PathVariable Long id) {
        workspaceService.deleteTopic(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }

    @PostMapping("/topics/{id}/append")
    public ApiResponse<WorkspaceDtos.AppendResponse> appendToTopic(@PathVariable Long id,
            @Valid @RequestBody WorkspaceDtos.AppendRequest req) {
        return ApiResponse.ok(workspaceService.appendToTopic(CurrentUser.userId(), id, req));
    }

    @PostMapping("/topics/{id}/analyze")
    public ApiResponse<WorkspaceDtos.AnalyzeResponse> analyzeTopic(@PathVariable Long id,
            @RequestBody(required = false) WorkspaceDtos.AnalyzeRequest req) {
        String mode = req == null ? null : req.mode();
        return ApiResponse.ok(workspaceService.analyzeTopic(CurrentUser.userId(), id, mode));
    }

    // ------------------------------------------------------------ 记录

    @PostMapping("/notes")
    public ApiResponse<WorkspaceDtos.NoteView> createNote(@Valid @RequestBody WorkspaceDtos.NoteRequest req) {
        return ApiResponse.ok(workspaceService.createNote(CurrentUser.userId(), req));
    }

    @GetMapping("/notes/{id}")
    public ApiResponse<WorkspaceDtos.NoteView> getNote(@PathVariable Long id) {
        return ApiResponse.ok(workspaceService.getNote(CurrentUser.userId(), id));
    }

    @PatchMapping("/notes/{id}")
    public ApiResponse<WorkspaceDtos.NoteView> updateNote(@PathVariable Long id,
            @Valid @RequestBody WorkspaceDtos.NoteUpdateRequest req) {
        return ApiResponse.ok(workspaceService.updateNote(CurrentUser.userId(), id, req));
    }

    @DeleteMapping("/notes/{id}")
    public ApiResponse<Void> deleteNote(@PathVariable Long id) {
        workspaceService.deleteNote(CurrentUser.userId(), id);
        return ApiResponse.ok();
    }

    @PostMapping("/notes/{id}/analyze")
    public ApiResponse<WorkspaceDtos.AnalyzeResponse> analyzeNote(@PathVariable Long id,
            @RequestBody(required = false) WorkspaceDtos.AnalyzeRequest req) {
        String mode = req == null ? null : req.mode();
        return ApiResponse.ok(workspaceService.analyzeNote(CurrentUser.userId(), id, mode));
    }

    // ------------------------------------------------------------ 文件分析

    @PostMapping("/files/analyze")
    public ApiResponse<WorkspaceDtos.NoteView> analyzeFile(@Valid @RequestBody WorkspaceDtos.FileAnalyzeRequest req) {
        return ApiResponse.ok(workspaceService.analyzeFile(CurrentUser.userId(), req));
    }

    // ------------------------------------------------------------ 导出

    @GetMapping("/export")
    public ResponseEntity<byte[]> export(@RequestParam String scope,
                                         @RequestParam Long id,
                                         @RequestParam(defaultValue = "md") String format) {
        WorkspaceExportService.ExportFile file = workspaceService.export(CurrentUser.userId(), scope, id, format);
        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.parseMediaType(file.contentType()));
        headers.setContentLength(file.data().length);
        String asciiName = "ai-workspace-" + scope + "-" + id + "." + file.format();
        String encoded = URLEncoder.encode(file.fileName(), StandardCharsets.UTF_8).replace("+", "%20");
        headers.set(HttpHeaders.CONTENT_DISPOSITION,
                "attachment; filename=\"" + asciiName + "\"; filename*=UTF-8''" + encoded);
        headers.set("X-Export-Filename", encoded);
        return new ResponseEntity<>(file.data(), headers, HttpStatus.OK);
    }
}
