package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.WorkspaceDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiNote;
import com.hx.huixienglish.domain.entity.AiProject;
import com.hx.huixienglish.domain.entity.AiTopic;
import com.hx.huixienglish.domain.mapper.AiNoteMapper;
import com.hx.huixienglish.domain.mapper.AiProjectMapper;
import com.hx.huixienglish.domain.mapper.AiTopicMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * AI 语音工作台业务：项目 / 主题（持续追加）/ 记录（语音转写、事务、想法、事项、文件），
 * 并串联上下文分析与 Markdown / Word / Excel 导出。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class WorkspaceService {

    private static final Set<String> NOTE_TYPES = Set.of("daily_task", "project_idea", "item", "file");
    private static final Set<String> SOURCES = Set.of("voice", "text", "file", "system");
    private static final int MAX_TOPIC_MATERIAL_CHARS = 24000;
    private static final int MAX_CONTEXT_NOTES = 8;

    private final AiProjectMapper projectMapper;
    private final AiTopicMapper topicMapper;
    private final AiNoteMapper noteMapper;
    private final WorkspaceAiService aiService;
    private final WorkspaceFileExtractor fileExtractor;
    private final WorkspaceExportService exportService;
    private final ObjectMapper objectMapper;

    // ------------------------------------------------------------ 概览与查询

    public WorkspaceDtos.OverviewResponse overview(Long userId) {
        List<AiProject> projects = projectMapper.selectList(new LambdaQueryWrapper<AiProject>()
                .eq(AiProject::getUserId, userId).orderByDesc(AiProject::getUpdatedAt));
        List<AiTopic> topics = topicMapper.selectList(new LambdaQueryWrapper<AiTopic>()
                .eq(AiTopic::getUserId, userId).orderByDesc(AiTopic::getUpdatedAt));
        Map<Long, String> projectNames = new HashMap<>();
        for (AiProject p : projects) {
            projectNames.put(p.getId(), p.getName());
        }
        Map<Long, String> topicNames = new HashMap<>();
        for (AiTopic t : topics) {
            topicNames.put(t.getId(), t.getName());
        }
        List<WorkspaceDtos.ProjectView> projectViews = new ArrayList<>();
        int projectLimit = 0;
        for (AiProject p : projects) {
            if (projectLimit++ >= 50) {
                break;
            }
            projectViews.add(toProjectView(p));
        }
        List<WorkspaceDtos.TopicView> topicViews = new ArrayList<>();
        int topicLimit = 0;
        for (AiTopic t : topics) {
            if (topicLimit++ >= 40) {
                break;
            }
            topicViews.add(toTopicView(t, projectNames));
        }
        List<AiNote> recentNotes = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).orderByDesc(AiNote::getCreatedAt).last("LIMIT 30"));
        List<WorkspaceDtos.NoteView> noteViews = new ArrayList<>();
        for (AiNote n : recentNotes) {
            noteViews.add(toNoteView(n, projectNames, topicNames));
        }
        return new WorkspaceDtos.OverviewResponse(projectViews, topicViews, noteViews);
    }

    public WorkspaceDtos.NoteView getNote(Long userId, Long noteId) {
        AiNote note = requireNote(userId, noteId);
        return toNoteView(note);
    }

    public WorkspaceDtos.TopicDetailView getTopicDetail(Long userId, Long topicId) {
        AiTopic topic = requireTopic(userId, topicId);
        List<AiNote> notes = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getTopicId, topicId)
                .orderByAsc(AiNote::getCreatedAt).last("LIMIT 200"));
        Map<Long, String> projectNames = new HashMap<>();
        AiProject project = findProject(userId, topic.getProjectId());
        if (project != null) {
            projectNames.put(project.getId(), project.getName());
        }
        Map<Long, String> topicNames = Map.of(topic.getId(), topic.getName());
        List<WorkspaceDtos.NoteView> noteViews = new ArrayList<>();
        for (AiNote n : notes) {
            noteViews.add(toNoteView(n, projectNames, topicNames));
        }
        return new WorkspaceDtos.TopicDetailView(toTopicView(topic, projectNames), noteViews);
    }

    // ------------------------------------------------------------ 项目

    public WorkspaceDtos.ProjectView createProject(Long userId, WorkspaceDtos.ProjectRequest req) {
        String name = req.name() == null ? "" : req.name().trim();
        if (name.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "项目名称不能为空");
        }
        LocalDateTime now = LocalDateTime.now();
        AiProject project = new AiProject();
        project.setUserId(userId);
        project.setName(clip(name, 120));
        project.setDescription(clip(req.description() == null ? "" : req.description().trim(), 800));
        project.setColor(normalizeColor(req.color()));
        project.setStatus("active");
        project.setCreatedAt(now);
        project.setUpdatedAt(now);
        projectMapper.insert(project);
        return toProjectView(project);
    }

    public WorkspaceDtos.ProjectView updateProject(Long userId, Long id, WorkspaceDtos.ProjectUpdateRequest req) {
        AiProject project = requireProject(userId, id);
        if (req.name() != null && !req.name().trim().isEmpty()) {
            project.setName(clip(req.name().trim(), 120));
        }
        if (req.description() != null) {
            project.setDescription(clip(req.description().trim(), 800));
        }
        if (req.color() != null && !req.color().trim().isEmpty()) {
            project.setColor(normalizeColor(req.color()));
        }
        if (req.status() != null && !req.status().trim().isEmpty()) {
            String status = req.status().trim().toLowerCase(Locale.ROOT);
            if (!"active".equals(status) && !"archived".equals(status)) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "项目状态不合法");
            }
            project.setStatus(status);
        }
        project.setUpdatedAt(LocalDateTime.now());
        projectMapper.updateById(project);
        return toProjectView(project);
    }

    public void deleteProject(Long userId, Long id) {
        requireProject(userId, id);
        LocalDateTime now = LocalDateTime.now();
        topicMapper.update(null, new LambdaUpdateWrapper<AiTopic>()
                .eq(AiTopic::getUserId, userId).eq(AiTopic::getProjectId, id)
                .set(AiTopic::getProjectId, null).set(AiTopic::getUpdatedAt, now));
        noteMapper.update(null, new LambdaUpdateWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getProjectId, id)
                .set(AiNote::getProjectId, null).set(AiNote::getUpdatedAt, now));
        projectMapper.deleteById(id);
    }

    // ------------------------------------------------------------ 主题

    public WorkspaceDtos.TopicView createTopic(Long userId, WorkspaceDtos.TopicRequest req) {
        String name = req.name() == null ? "" : req.name().trim();
        if (name.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "主题名称不能为空");
        }
        AiProject project = null;
        if (req.projectId() != null) {
            project = requireProject(userId, req.projectId());
        }
        LocalDateTime now = LocalDateTime.now();
        AiTopic topic = new AiTopic();
        topic.setUserId(userId);
        topic.setProjectId(req.projectId());
        topic.setName(clip(name, 160));
        topic.setDescription(clip(req.description() == null ? "" : req.description().trim(), 1000));
        topic.setCreatedAt(now);
        topic.setUpdatedAt(now);
        topicMapper.insert(topic);
        Map<Long, String> projectNames = new HashMap<>();
        if (project != null) {
            projectNames.put(project.getId(), project.getName());
        }
        return toTopicView(topic, projectNames);
    }

    public WorkspaceDtos.TopicView updateTopic(Long userId, Long id, WorkspaceDtos.TopicUpdateRequest req) {
        AiTopic topic = requireTopic(userId, id);
        if (req.name() != null && !req.name().trim().isEmpty()) {
            topic.setName(clip(req.name().trim(), 160));
        }
        if (req.description() != null) {
            topic.setDescription(clip(req.description().trim(), 1000));
        }
        if (req.projectId() != null) {
            requireProject(userId, req.projectId());
            topic.setProjectId(req.projectId());
        }
        topic.setUpdatedAt(LocalDateTime.now());
        topicMapper.updateById(topic);
        return toTopicView(topic);
    }

    public void deleteTopic(Long userId, Long id) {
        requireTopic(userId, id);
        noteMapper.update(null, new LambdaUpdateWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getTopicId, id)
                .set(AiNote::getTopicId, null).set(AiNote::getUpdatedAt, LocalDateTime.now()));
        topicMapper.deleteById(id);
    }

    public WorkspaceDtos.AppendResponse appendToTopic(Long userId, Long topicId, WorkspaceDtos.AppendRequest req) {
        AiTopic topic = requireTopic(userId, topicId);
        String content = normalizeContent(req.content());
        String source = normalizeSource(req.source(), "text");
        String title = normalizeTitle(req.title(), content, "item");
        LocalDateTime now = LocalDateTime.now();
        AiNote note = new AiNote();
        note.setUserId(userId);
        note.setProjectId(topic.getProjectId());
        note.setTopicId(topicId);
        note.setNoteType("item");
        note.setTitle(title);
        note.setContent(content);
        note.setSource(source);
        note.setFileName("");
        note.setCreatedAt(now);
        note.setUpdatedAt(now);
        noteMapper.insert(note);
        touchTopicAndProject(userId, note.getTopicId(), note.getProjectId());
        if (Boolean.TRUE.equals(req.analyze())) {
            WorkspaceDtos.AnalyzeResponse analyzed = analyzeTopic(userId, topicId, "deep");
            return new WorkspaceDtos.AppendResponse(getNote(userId, note.getId()), analyzed.topic());
        }
        return new WorkspaceDtos.AppendResponse(getNote(userId, note.getId()), toTopicView(requireTopic(userId, topicId)));
    }

    // ------------------------------------------------------------ 记录

    public WorkspaceDtos.NoteView createNote(Long userId, WorkspaceDtos.NoteRequest req) {
        String content = normalizeContent(req.content());
        String noteType = normalizeNoteType(req.noteType(), "daily_task");
        String source = normalizeSource(req.source(), "text");
        String title = normalizeTitle(req.title(), content, noteType);
        Long[] refs = resolveRefs(userId, req.projectId(), req.topicId());
        LocalDateTime now = LocalDateTime.now();
        AiNote note = new AiNote();
        note.setUserId(userId);
        note.setProjectId(refs[0]);
        note.setTopicId(refs[1]);
        note.setNoteType(noteType);
        note.setTitle(title);
        note.setContent(content);
        note.setSource(source);
        note.setFileName(clip(req.fileName() == null ? "" : req.fileName().trim(), 255));
        note.setCreatedAt(now);
        note.setUpdatedAt(now);
        noteMapper.insert(note);
        touchTopicAndProject(userId, note.getTopicId(), note.getProjectId());
        if (Boolean.TRUE.equals(req.analyze())) {
            return analyzeNote(userId, note.getId(), "deep").note();
        }
        return getNote(userId, note.getId());
    }

    public WorkspaceDtos.NoteView updateNote(Long userId, Long noteId, WorkspaceDtos.NoteUpdateRequest req) {
        AiNote note = requireNote(userId, noteId);
        boolean contentChanged = false;
        if (req.content() != null) {
            String content = normalizeContent(req.content());
            if (!content.equals(note.getContent())) {
                note.setContent(content);
                contentChanged = true;
            }
        }
        if (req.title() != null && !req.title().trim().isEmpty()) {
            note.setTitle(clip(req.title().trim(), 200));
        }
        if (req.noteType() != null && !req.noteType().trim().isEmpty()) {
            note.setNoteType(normalizeNoteType(req.noteType(), note.getNoteType()));
        }
        Long projectId = req.projectId() != null ? req.projectId() : note.getProjectId();
        Long topicId = req.topicId() != null ? req.topicId() : note.getTopicId();
        Long[] refs = resolveRefs(userId, projectId, topicId);
        note.setProjectId(refs[0]);
        note.setTopicId(refs[1]);
        if (contentChanged) {
            note.setAnalysisJson(null);
            note.setAnalyzedAt(null);
        }
        note.setUpdatedAt(LocalDateTime.now());
        noteMapper.updateById(note);
        touchTopicAndProject(userId, note.getTopicId(), note.getProjectId());
        return getNote(userId, noteId);
    }

    public void deleteNote(Long userId, Long noteId) {
        requireNote(userId, noteId);
        noteMapper.deleteById(noteId);
    }

    public WorkspaceDtos.AnalyzeResponse analyzeNote(Long userId, Long noteId, String mode) {
        AiNote note = requireNote(userId, noteId);
        String normalizedMode = WorkspaceAiService.normalizeMode(mode);
        String context = buildNoteContext(userId, note);
        String label = WorkspaceExportService.typeLabel(note.getNoteType()) + "：" + note.getTitle();
        WorkspaceDtos.AnalysisView analysis = aiService.analyze(userId, normalizedMode, label,
                note.getContent(), context);
        LocalDateTime now = LocalDateTime.now();
        note.setAnalysisJson(writeAnalysisJson(analysis));
        note.setAnalyzedAt(now);
        note.setUpdatedAt(now);
        noteMapper.updateById(note);
        return new WorkspaceDtos.AnalyzeResponse(analysis, getNote(userId, noteId), null);
    }

    public WorkspaceDtos.AnalyzeResponse analyzeTopic(Long userId, Long topicId, String mode) {
        AiTopic topic = requireTopic(userId, topicId);
        String normalizedMode = WorkspaceAiService.normalizeMode(mode);
        List<AiNote> notes = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getTopicId, topicId)
                .orderByAsc(AiNote::getCreatedAt).last("LIMIT 100"));
        if (notes.isEmpty() && (topic.getDescription() == null || topic.getDescription().isBlank())) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "主题暂无内容可分析，请先追加记录");
        }
        StringBuilder material = new StringBuilder();
        if (topic.getDescription() != null && !topic.getDescription().isBlank()) {
            material.append("主题说明：").append(topic.getDescription().trim()).append("\n\n");
        }
        int truncated = 0;
        for (AiNote note : notes) {
            String block = "【记录 " + WorkspaceExportService.formatTime(note.getCreatedAt()) + " · "
                    + WorkspaceExportService.typeLabel(note.getNoteType()) + " · " + note.getTitle() + "】\n"
                    + note.getContent().trim() + "\n\n";
            if (material.length() + block.length() > MAX_TOPIC_MATERIAL_CHARS) {
                truncated = 1;
                break;
            }
            material.append(block);
        }
        if (truncated == 1) {
            material.append("（主题内记录较多，以上为较早记录，更多内容请按记录分别分析）\n");
        }
        String context = buildTopicContext(userId, topic);
        String label = "主题：" + topic.getName();
        WorkspaceDtos.AnalysisView analysis = aiService.analyze(userId, normalizedMode, label,
                material.toString(), context);
        LocalDateTime now = LocalDateTime.now();
        topic.setAnalysisJson(writeAnalysisJson(analysis));
        topic.setAnalyzedAt(now);
        topic.setUpdatedAt(now);
        topicMapper.updateById(topic);
        return new WorkspaceDtos.AnalyzeResponse(analysis, null, toTopicView(topic));
    }

    public WorkspaceDtos.NoteView analyzeFile(Long userId, WorkspaceDtos.FileAnalyzeRequest req) {
        String fileName = req.fileName() == null ? "" : req.fileName().trim();
        byte[] bytes;
        try {
            String raw = req.contentBase64() == null ? "" : req.contentBase64().trim();
            int marker = raw.indexOf("base64,");
            if (marker >= 0) {
                raw = raw.substring(marker + 7);
            }
            raw = raw.replaceAll("\\s+", "");
            bytes = Base64.getDecoder().decode(raw);
        } catch (IllegalArgumentException e) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "文件内容不是有效的 Base64 编码");
        }
        WorkspaceFileExtractor.ExtractedFile extracted = fileExtractor.extract(fileName, bytes);
        Long[] refs = resolveRefs(userId, req.projectId(), req.topicId());
        String noteType = normalizeNoteType(req.noteType(), "file");
        LocalDateTime now = LocalDateTime.now();
        AiNote note = new AiNote();
        note.setUserId(userId);
        note.setProjectId(refs[0]);
        note.setTopicId(refs[1]);
        note.setNoteType(noteType);
        note.setTitle(clip(fileName.isEmpty() ? "文件资料" : fileName, 200));
        note.setContent(extracted.text());
        note.setSource("file");
        note.setFileName(clip(fileName, 255));
        note.setCreatedAt(now);
        note.setUpdatedAt(now);
        noteMapper.insert(note);
        touchTopicAndProject(userId, note.getTopicId(), note.getProjectId());
        return analyzeNote(userId, note.getId(), req.mode() == null || req.mode().isBlank() ? "deep" : req.mode()).note();
    }

    // ------------------------------------------------------------ 导出

    public WorkspaceExportService.ExportFile export(Long userId, String scope, Long id, String format) {
        String normalizedScope = scope == null ? "" : scope.trim().toLowerCase(Locale.ROOT);
        WorkspaceExportService.ExportDoc doc;
        switch (normalizedScope) {
            case "note" -> {
                WorkspaceDtos.NoteView note = getNote(userId, id);
                List<String> meta = new ArrayList<>();
                meta.add("类型：" + WorkspaceExportService.typeLabel(note.noteType()));
                meta.add("创建时间：" + WorkspaceExportService.formatTime(note.createdAt()));
                meta.add("来源：" + sourceLabel(note.source()));
                if (note.projectName() != null && !note.projectName().isBlank()) {
                    meta.add("所属项目：" + note.projectName());
                }
                if (note.topicName() != null && !note.topicName().isBlank()) {
                    meta.add("所属主题：" + note.topicName());
                }
                if (note.fileName() != null && !note.fileName().isBlank()) {
                    meta.add("文件名：" + note.fileName());
                }
                doc = new WorkspaceExportService.ExportDoc(note.title(), "AI 工作台 · " + WorkspaceExportService.typeLabel(note.noteType()),
                        meta, note.content(), note.analysis(), Collections.emptyList());
            }
            case "topic" -> {
                WorkspaceDtos.TopicDetailView detail = getTopicDetail(userId, id);
                WorkspaceDtos.TopicView topic = detail.topic();
                List<String> meta = new ArrayList<>();
                meta.add("所属项目：" + (topic.projectName() == null || topic.projectName().isBlank() ? "未关联" : topic.projectName()));
                meta.add("记录数：" + topic.noteCount());
                meta.add("更新时间：" + WorkspaceExportService.formatTime(topic.updatedAt()));
                meta.add("最近分析：" + WorkspaceExportService.formatTime(topic.analyzedAt()));
                List<WorkspaceExportService.Entry> entries = new ArrayList<>();
                for (WorkspaceDtos.NoteView note : detail.notes()) {
                    String noteMeta = WorkspaceExportService.formatTime(note.createdAt()) + " · "
                            + WorkspaceExportService.typeLabel(note.noteType()) + " · " + sourceLabel(note.source());
                    entries.add(new WorkspaceExportService.Entry(note.title(), noteMeta, note.content(), note.analysis()));
                }
                doc = new WorkspaceExportService.ExportDoc(topic.name(), "AI 工作台 · 主题资料汇编", meta,
                        topic.description(), topic.analysis(), entries);
            }
            case "project" -> {
                AiProject project = requireProject(userId, id);
                WorkspaceDtos.ProjectView pv = toProjectView(project);
                List<AiTopic> topics = topicMapper.selectList(new LambdaQueryWrapper<AiTopic>()
                        .eq(AiTopic::getUserId, userId).eq(AiTopic::getProjectId, id)
                        .orderByDesc(AiTopic::getUpdatedAt));
                List<AiNote> notes = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                        .eq(AiNote::getUserId, userId).eq(AiNote::getProjectId, id)
                        .orderByDesc(AiNote::getCreatedAt).last("LIMIT 200"));
                Map<Long, String> topicNames = new HashMap<>();
                for (AiTopic t : topics) {
                    topicNames.put(t.getId(), t.getName());
                }
                Map<Long, String> projectNames = Map.of(project.getId(), project.getName());
                List<String> meta = new ArrayList<>();
                meta.add("状态：" + ("archived".equals(pv.status()) ? "已归档" : "进行中"));
                meta.add("主题数：" + pv.topicCount());
                meta.add("记录数：" + pv.noteCount());
                meta.add("更新时间：" + WorkspaceExportService.formatTime(pv.updatedAt()));
                List<WorkspaceExportService.Entry> entries = new ArrayList<>();
                for (AiTopic t : topics) {
                    int count = countNotesByTopic(userId, t.getId());
                    entries.add(new WorkspaceExportService.Entry("主题 · " + t.getName(),
                            "记录 " + count + " 条 · 更新 " + WorkspaceExportService.formatTime(t.getUpdatedAt()),
                            t.getDescription(), parseAnalysisJson(t.getAnalysisJson())));
                }
                for (AiNote n : notes) {
                    String topicName = n.getTopicId() == null ? "" : topicNames.getOrDefault(n.getTopicId(), "");
                    String noteMeta = WorkspaceExportService.formatTime(n.getCreatedAt()) + " · "
                            + WorkspaceExportService.typeLabel(n.getNoteType())
                            + (topicName.isBlank() ? "" : " · 主题：" + topicName);
                    entries.add(new WorkspaceExportService.Entry("记录 · " + n.getTitle(), noteMeta, n.getContent(),
                            parseAnalysisJson(n.getAnalysisJson())));
                }
                doc = new WorkspaceExportService.ExportDoc(project.getName(), "AI 工作台 · 项目资料汇编", meta,
                        project.getDescription(), null, entries);
            }
            default -> throw new BusinessException(ErrorCode.PARAM_INVALID, "不支持的导出范围，仅支持 note / topic / project");
        }
        return exportService.export(doc, format);
    }

    // ------------------------------------------------------------ 上下文构建

    private String buildNoteContext(Long userId, AiNote note) {
        StringBuilder ctx = new StringBuilder();
        AiProject project = findProject(userId, note.getProjectId());
        if (project != null) {
            appendProjectInfo(ctx, project);
        }
        AiTopic topic = note.getTopicId() == null ? null : findTopic(userId, note.getTopicId());
        if (topic != null) {
            ctx.append("所属主题：").append(topic.getName());
            if (topic.getDescription() != null && !topic.getDescription().isBlank()) {
                ctx.append("（").append(clip(topic.getDescription().replaceAll("\\s+", " "), 300)).append("）");
            }
            ctx.append("\n");
            appendPreviousTopicAnalysis(ctx, topic);
            List<AiNote> siblings = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                    .eq(AiNote::getUserId, userId).eq(AiNote::getTopicId, topic.getId())
                    .ne(AiNote::getId, note.getId())
                    .orderByDesc(AiNote::getCreatedAt).last("LIMIT " + MAX_CONTEXT_NOTES));
            Collections.reverse(siblings);
            if (!siblings.isEmpty()) {
                ctx.append("主题内其他记录（按时间顺序，供关联参考）：\n");
                for (AiNote s : siblings) {
                    ctx.append("- [").append(WorkspaceExportService.formatTime(s.getCreatedAt())).append("] ")
                            .append(s.getTitle()).append("：")
                            .append(clip(s.getContent().replaceAll("\\s+", " "), 500)).append("\n");
                }
            }
        } else if (project != null) {
            List<AiNote> recent = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                    .eq(AiNote::getUserId, userId).eq(AiNote::getProjectId, project.getId())
                    .ne(AiNote::getId, note.getId())
                    .orderByDesc(AiNote::getCreatedAt).last("LIMIT 6"));
            if (!recent.isEmpty()) {
                ctx.append("项目内最近记录（供关联参考）：\n");
                for (AiNote s : recent) {
                    ctx.append("- [").append(WorkspaceExportService.formatTime(s.getCreatedAt())).append("] ")
                            .append(s.getTitle()).append("：")
                            .append(clip(s.getContent().replaceAll("\\s+", " "), 400)).append("\n");
                }
            }
        }
        if (project != null && topic == null) {
            List<AiTopic> siblingTopics = topicMapper.selectList(new LambdaQueryWrapper<AiTopic>()
                    .eq(AiTopic::getUserId, userId).eq(AiTopic::getProjectId, project.getId())
                    .orderByDesc(AiTopic::getUpdatedAt).last("LIMIT 10"));
            if (!siblingTopics.isEmpty()) {
                ctx.append("项目内主题：");
                for (int i = 0; i < siblingTopics.size(); i++) {
                    if (i > 0) {
                        ctx.append("；");
                    }
                    ctx.append(siblingTopics.get(i).getName());
                }
                ctx.append("\n");
            }
        }
        return ctx.toString().trim();
    }

    private String buildTopicContext(Long userId, AiTopic topic) {
        StringBuilder ctx = new StringBuilder();
        AiProject project = findProject(userId, topic.getProjectId());
        if (project != null) {
            appendProjectInfo(ctx, project);
            List<AiTopic> siblings = topicMapper.selectList(new LambdaQueryWrapper<AiTopic>()
                    .eq(AiTopic::getUserId, userId).eq(AiTopic::getProjectId, project.getId())
                    .ne(AiTopic::getId, topic.getId())
                    .orderByDesc(AiTopic::getUpdatedAt).last("LIMIT 10"));
            if (!siblings.isEmpty()) {
                ctx.append("项目内其他主题：\n");
                for (AiTopic s : siblings) {
                    ctx.append("- ").append(s.getName());
                    if (s.getDescription() != null && !s.getDescription().isBlank()) {
                        ctx.append("（").append(clip(s.getDescription().replaceAll("\\s+", " "), 160)).append("）");
                    }
                    ctx.append("\n");
                }
            }
            List<AiNote> otherNotes = noteMapper.selectList(new LambdaQueryWrapper<AiNote>()
                    .eq(AiNote::getUserId, userId).eq(AiNote::getProjectId, project.getId())
                    .and(w -> w.isNull(AiNote::getTopicId).or().ne(AiNote::getTopicId, topic.getId()))
                    .orderByDesc(AiNote::getCreatedAt).last("LIMIT 5"));
            if (!otherNotes.isEmpty()) {
                ctx.append("项目内其他记录（供关联参考）：\n");
                for (AiNote n : otherNotes) {
                    ctx.append("- [").append(WorkspaceExportService.formatTime(n.getCreatedAt())).append("] ")
                            .append(n.getTitle()).append("：")
                            .append(clip(n.getContent().replaceAll("\\s+", " "), 300)).append("\n");
                }
            }
        }
        appendPreviousTopicAnalysis(ctx, topic);
        return ctx.toString().trim();
    }

    private void appendProjectInfo(StringBuilder ctx, AiProject project) {
        ctx.append("所属项目：").append(project.getName());
        if (project.getDescription() != null && !project.getDescription().isBlank()) {
            ctx.append("（").append(clip(project.getDescription().replaceAll("\\s+", " "), 300)).append("）");
        }
        ctx.append("\n");
    }

    private void appendPreviousTopicAnalysis(StringBuilder ctx, AiTopic topic) {
        WorkspaceDtos.AnalysisView prev = parseAnalysisJson(topic.getAnalysisJson());
        if (prev != null && prev.mode() != null) {
            if (prev.summary() != null && !prev.summary().isBlank()) {
                ctx.append("主题已有分析摘要（供延续，不可照抄）：").append(clip(prev.summary(), 260)).append("\n");
            }
            if (prev.conclusion() != null && !prev.conclusion().isBlank()) {
                ctx.append("主题已有结论（供延续）：").append(clip(prev.conclusion(), 220)).append("\n");
            }
        }
    }

    // ------------------------------------------------------------ 视图转换与辅助

    private WorkspaceDtos.ProjectView toProjectView(AiProject p) {
        int topicCount = countTopicsByProject(p.getUserId(), p.getId());
        int noteCount = countNotesByProject(p.getUserId(), p.getId());
        return new WorkspaceDtos.ProjectView(p.getId(), p.getName(), nvl(p.getDescription()), p.getColor(),
                nvl(p.getStatus(), "active"), topicCount, noteCount, p.getCreatedAt(), p.getUpdatedAt());
    }

    private WorkspaceDtos.TopicView toTopicView(AiTopic t) {
        Map<Long, String> projectNames = new HashMap<>();
        AiProject project = findProject(t.getUserId(), t.getProjectId());
        if (project != null) {
            projectNames.put(project.getId(), project.getName());
        }
        return toTopicView(t, projectNames);
    }

    private WorkspaceDtos.TopicView toTopicView(AiTopic t, Map<Long, String> projectNames) {
        String projectName = t.getProjectId() == null ? null : projectNames.get(t.getProjectId());
        int noteCount = countNotesByTopic(t.getUserId(), t.getId());
        WorkspaceDtos.AnalysisView analysis = parseAnalysisJson(t.getAnalysisJson());
        return new WorkspaceDtos.TopicView(t.getId(), t.getName(), nvl(t.getDescription()), t.getProjectId(),
                projectName, noteCount, analysis, t.getAnalyzedAt(), t.getCreatedAt(), t.getUpdatedAt());
    }

    private WorkspaceDtos.NoteView toNoteView(AiNote n) {
        Map<Long, String> projectNames = new HashMap<>();
        AiProject project = findProject(n.getUserId(), n.getProjectId());
        if (project != null) {
            projectNames.put(project.getId(), project.getName());
        }
        Map<Long, String> topicNames = new HashMap<>();
        AiTopic topic = findTopic(n.getUserId(), n.getTopicId());
        if (topic != null) {
            topicNames.put(topic.getId(), topic.getName());
        }
        return toNoteView(n, projectNames, topicNames);
    }

    private WorkspaceDtos.NoteView toNoteView(AiNote n, Map<Long, String> projectNames, Map<Long, String> topicNames) {
        String projectName = n.getProjectId() == null ? null : projectNames.get(n.getProjectId());
        String topicName = n.getTopicId() == null ? null : topicNames.get(n.getTopicId());
        WorkspaceDtos.AnalysisView analysis = parseAnalysisJson(n.getAnalysisJson());
        return new WorkspaceDtos.NoteView(n.getId(), n.getNoteType(), n.getTitle(), n.getContent(), n.getSource(),
                nvl(n.getFileName()), n.getProjectId(), n.getTopicId(), projectName, topicName, analysis,
                n.getAnalyzedAt(), n.getCreatedAt(), n.getUpdatedAt());
    }

    private WorkspaceDtos.AnalysisView parseAnalysisJson(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            return objectMapper.readValue(json, WorkspaceDtos.AnalysisView.class);
        } catch (Exception e) {
            log.warn("parse analysis json failed: {}", e.getMessage());
            return null;
        }
    }

    private String writeAnalysisJson(WorkspaceDtos.AnalysisView analysis) {
        try {
            return objectMapper.writeValueAsString(analysis);
        } catch (Exception e) {
            throw new BusinessException(ErrorCode.SYSTEM_ERROR, "分析结果保存失败");
        }
    }

    private AiProject requireProject(Long userId, Long id) {
        AiProject project = findProject(userId, id);
        if (project == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "项目不存在");
        }
        return project;
    }

    private AiProject findProject(Long userId, Long id) {
        if (userId == null || id == null) {
            return null;
        }
        AiProject project = projectMapper.selectById(id);
        return project != null && userId.equals(project.getUserId()) ? project : null;
    }

    private AiTopic requireTopic(Long userId, Long id) {
        AiTopic topic = findTopic(userId, id);
        if (topic == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "主题不存在");
        }
        return topic;
    }

    private AiTopic findTopic(Long userId, Long id) {
        if (userId == null || id == null) {
            return null;
        }
        AiTopic topic = topicMapper.selectById(id);
        return topic != null && userId.equals(topic.getUserId()) ? topic : null;
    }

    private AiNote requireNote(Long userId, Long id) {
        if (userId == null || id == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "记录不存在");
        }
        AiNote note = noteMapper.selectById(id);
        if (note == null || !userId.equals(note.getUserId())) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "记录不存在");
        }
        return note;
    }

    private Long[] resolveRefs(Long userId, Long projectId, Long topicId) {
        AiTopic topic = null;
        if (topicId != null) {
            topic = requireTopic(userId, topicId);
        }
        Long resolvedProject = projectId;
        if (resolvedProject == null && topic != null) {
            resolvedProject = topic.getProjectId();
        }
        if (resolvedProject != null) {
            requireProject(userId, resolvedProject);
        }
        if (topic != null && topic.getProjectId() != null && resolvedProject != null
                && !topic.getProjectId().equals(resolvedProject)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "所选主题不属于该项目");
        }
        return new Long[]{resolvedProject, topicId};
    }

    private int countTopicsByProject(Long userId, Long projectId) {
        if (projectId == null) {
            return 0;
        }
        Long count = topicMapper.selectCount(new LambdaQueryWrapper<AiTopic>()
                .eq(AiTopic::getUserId, userId).eq(AiTopic::getProjectId, projectId));
        return count == null ? 0 : count.intValue();
    }

    private int countNotesByProject(Long userId, Long projectId) {
        if (projectId == null) {
            return 0;
        }
        Long count = noteMapper.selectCount(new LambdaQueryWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getProjectId, projectId));
        return count == null ? 0 : count.intValue();
    }

    private int countNotesByTopic(Long userId, Long topicId) {
        if (topicId == null) {
            return 0;
        }
        Long count = noteMapper.selectCount(new LambdaQueryWrapper<AiNote>()
                .eq(AiNote::getUserId, userId).eq(AiNote::getTopicId, topicId));
        return count == null ? 0 : count.intValue();
    }

    private void touchTopicAndProject(Long userId, Long topicId, Long projectId) {
        LocalDateTime now = LocalDateTime.now();
        if (topicId != null) {
            topicMapper.update(null, new LambdaUpdateWrapper<AiTopic>()
                    .eq(AiTopic::getUserId, userId).eq(AiTopic::getId, topicId)
                    .set(AiTopic::getUpdatedAt, now));
        }
        if (projectId != null) {
            projectMapper.update(null, new LambdaUpdateWrapper<AiProject>()
                    .eq(AiProject::getUserId, userId).eq(AiProject::getId, projectId)
                    .set(AiProject::getUpdatedAt, now));
        }
    }

    private String normalizeContent(String raw) {
        if (raw == null) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "记录内容不能为空");
        }
        String content = raw.replace("\r\n", "\n").replace('\r', '\n').trim();
        if (content.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "记录内容不能为空");
        }
        if (content.length() > 60000) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "单条记录不能超过 60000 字符");
        }
        return content;
    }

    private String normalizeNoteType(String raw, String fallback) {
        if (raw == null || raw.trim().isEmpty()) {
            return fallback;
        }
        String type = raw.trim().toLowerCase(Locale.ROOT);
        if (!NOTE_TYPES.contains(type)) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "记录类型不合法");
        }
        return type;
    }

    private String normalizeSource(String raw, String fallback) {
        if (raw == null || raw.trim().isEmpty()) {
            return fallback;
        }
        String source = raw.trim().toLowerCase(Locale.ROOT);
        if (!SOURCES.contains(source)) {
            return fallback;
        }
        return source;
    }

    private String normalizeTitle(String raw, String content, String noteType) {
        if (raw != null && !raw.trim().isEmpty()) {
            return clip(raw.trim(), 200);
        }
        String firstLine = content == null ? "" : content.split("\n", 2)[0].trim();
        firstLine = firstLine.replaceAll("^#+\\s*", "").replaceAll("\\s+", " ").trim();
        if (!firstLine.isEmpty()) {
            return clip(firstLine, 36);
        }
        return switch (noteType) {
            case "project_idea" -> "项目想法";
            case "item" -> "事项";
            case "file" -> "文件资料";
            default -> "日常事务";
        };
    }

    private String normalizeColor(String raw) {
        if (raw == null || raw.trim().isEmpty()) {
            return "#1F6F5C";
        }
        String color = raw.trim();
        if (!color.matches("^#[0-9A-Fa-f]{6}$")) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "颜色值需为 #RRGGBB 格式");
        }
        return color.toUpperCase(Locale.ROOT);
    }

    private String sourceLabel(String source) {
        if (source == null) {
            return "文字";
        }
        return switch (source) {
            case "voice" -> "语音转文字";
            case "file" -> "文件导入";
            case "system" -> "系统生成";
            default -> "文字";
        };
    }

    private static String clip(String value, int maxLen) {
        if (value == null) {
            return "";
        }
        String v = value.trim();
        return v.length() <= maxLen ? v : v.substring(0, maxLen);
    }

    private static String nvl(String value) {
        return value == null ? "" : value;
    }

    private static String nvl(String value, String fallback) {
        return value == null ? fallback : value;
    }
}
