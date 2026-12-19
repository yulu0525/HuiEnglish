package com.hx.huixienglish.application.service.meeting;

import com.hx.huixienglish.application.dto.MeetingDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.extern.slf4j.Slf4j;
import org.apache.poi.ss.usermodel.BorderStyle;
import org.apache.poi.ss.usermodel.Cell;
import org.apache.poi.ss.usermodel.CellStyle;
import org.apache.poi.ss.usermodel.FillPatternType;
import org.apache.poi.ss.usermodel.Font;
import org.apache.poi.ss.usermodel.IndexedColors;
import org.apache.poi.ss.usermodel.Row;
import org.apache.poi.ss.usermodel.VerticalAlignment;
import org.apache.poi.xssf.usermodel.XSSFSheet;
import org.apache.poi.xssf.usermodel.XSSFWorkbook;
import org.apache.poi.xwpf.usermodel.XWPFDocument;
import org.apache.poi.xwpf.usermodel.XWPFParagraph;
import org.apache.poi.xwpf.usermodel.XWPFRun;
import org.apache.poi.xwpf.usermodel.XWPFTable;
import org.apache.poi.xwpf.usermodel.XWPFTableCell;
import org.apache.poi.xwpf.usermodel.XWPFTableRow;
import org.springframework.stereotype.Service;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * 会议纪要导出：Markdown / Word(.docx) / Excel(.xlsx)。
 * 内容包含：会议概览、AI 总结与待办、待确认的说话人识别结果、说话人列表、按说话人整理及按时间顺序的带时间戳原文。
 */
@Slf4j
@Service
public class MeetingExportService {

    private static final DateTimeFormatter TIME_FMT = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm");
    private static final DateTimeFormatter FILE_TIME_FMT = DateTimeFormatter.ofPattern("yyyyMMdd_HHmmss");
    private static final int CELL_MAX_CHARS = 30000;

    public record ExportFile(byte[] data, String fileName, String contentType, String format) {
    }

    public ExportFile export(MeetingDtos.MeetingDetail detail, String rawFormat) {
        String format = normalizeFormat(rawFormat);
        MeetingDtos.MeetingView meeting = detail.meeting();
        byte[] data;
        String contentType;
        try {
            switch (format) {
                case "md" -> {
                    data = renderMarkdown(detail).getBytes(StandardCharsets.UTF_8);
                    contentType = "text/markdown; charset=UTF-8";
                }
                case "docx" -> {
                    data = renderDocx(detail);
                    contentType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
                }
                default -> {
                    data = renderXlsx(detail);
                    contentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
                }
            }
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.error("export meeting failed id={} format={}", meeting.id(), format, e);
            throw new BusinessException(ErrorCode.SYSTEM_ERROR, "导出会议纪要失败，请稍后重试");
        }
        return new ExportFile(data, safeFileName(meeting.title(), format), contentType, format);
    }

    private static String normalizeFormat(String raw) {
        String f = raw == null ? "md" : raw.trim().toLowerCase(Locale.ROOT);
        return switch (f) {
            case "md", "markdown" -> "md";
            case "docx", "word" -> "docx";
            case "xlsx", "excel" -> "xlsx";
            default -> throw new BusinessException(ErrorCode.PARAM_INVALID, "不支持的导出格式，仅支持 md / docx / xlsx");
        };
    }

    // ------------------------------------------------------------ 标签

    private static String sourceLabel(String source) {
        return "record".equals(source) ? "应用内录制" : "上传音频";
    }

    private static String featureLabel(String status) {
        if ("ok".equals(status)) {
            return "已提取声学特征";
        }
        if ("low".equals(status)) {
            return "有效语音不足";
        }
        return "未提取";
    }

    private static String recognitionLabel(String status) {
        return switch (status == null ? "" : status) {
            case "auto" -> "自动识别（待人工核对）";
            case "pending" -> "待确认";
            case "manual" -> "人工确认";
            default -> "未识别";
        };
    }

    private static String personLabel(MeetingDtos.SpeakerView speaker) {
        if (speaker.personId() == null) {
            return "";
        }
        String alias = speaker.personAlias() == null ? "" : speaker.personAlias().trim();
        return alias.isEmpty() ? speaker.displayName() : speaker.displayName() + "（" + alias + "）";
    }

    private static String durationLabel(long ms) {
        long total = Math.max(0, ms / 1000);
        long h = total / 3600;
        long m = (total % 3600) / 60;
        long s = total % 60;
        return h > 0 ? String.format("%d:%02d:%02d", h, m, s) : String.format("%02d:%02d", m, s);
    }

    private static String formatTime(LocalDateTime time) {
        return time == null ? "" : TIME_FMT.format(time);
    }

    private static String safe(String value) {
        return value == null ? "" : value;
    }

    private static String safeFileName(String title, String format) {
        String base = title == null || title.isBlank() ? "会议纪要" : title.trim();
        base = base.replaceAll("[\\\\/:*?\"<>|\\r\\n]+", "_").replaceAll("\\s+", " ");
        if (base.length() > 40) {
            base = base.substring(0, 40);
        }
        return base + "_会议纪要_" + FILE_TIME_FMT.format(LocalDateTime.now()) + "." + format;
    }

    private List<String> metaLines(MeetingDtos.MeetingDetail detail) {
        MeetingDtos.MeetingView m = detail.meeting();
        List<String> meta = new ArrayList<>();
        meta.add("导出时间：" + formatTime(LocalDateTime.now()));
        meta.add("会议时间：" + formatTime(m.createdAt()) + " · 音频时长：" + durationLabel(m.durationMs()));
        meta.add("来源：" + sourceLabel(m.source()) + " · 文件：" + safe(m.fileName())
                + "（" + String.format(Locale.ROOT, "%.1f", m.fileSize() / 1024.0 / 1024.0) + " MB）");
        meta.add("说话人：" + m.speakerCount() + " 位 · 发言片段：" + m.segmentCount() + " 段 · 待确认说话人："
                + detail.pendingSpeakerCount());
        meta.add("存储：" + ("oss".equals(m.storageProvider()) ? "阿里云 OSS（" + safe(m.bucket()) + "）" : "本地调试存储"));
        if (!safe(m.errorMessage()).isBlank()) {
            meta.add("转写提示：" + m.errorMessage());
        }
        return meta;
    }

    // ------------------------------------------------------------ Markdown

    private String renderMarkdown(MeetingDtos.MeetingDetail detail) {
        MeetingDtos.MeetingView m = detail.meeting();
        StringBuilder sb = new StringBuilder();
        sb.append("# ").append(safe(m.title()).isBlank() ? "会议纪要" : m.title()).append("\n\n");
        for (String line : metaLines(detail)) {
            sb.append("- ").append(line).append("\n");
        }
        sb.append("\n");

        sb.append("## 一、会议总结\n\n");
        appendSummaryMarkdown(sb, detail.summary());

        sb.append("## 二、待确认的说话人识别结果\n\n");
        List<MeetingDtos.SpeakerView> pending = pendingSpeakers(detail);
        if (pending.isEmpty()) {
            sb.append("无待确认的说话人识别结果。\n\n");
        } else {
            sb.append("> 以下为基于声学特征匹配给出的候选姓名，尚未确认；请在 App 会议详情中确认或改选，确认后会自动保存该说话人的声纹特征。\n\n");
            sb.append("| 会议内标签 | 候选姓名 | 别名 | 相似度 | 说明 |\n|---|---|---|---|---|\n");
            for (MeetingDtos.SpeakerView s : pending) {
                sb.append("| ").append(mdCell(s.autoLabel())).append(" | ").append(mdCell(s.candidateName()))
                        .append(" | ").append(mdCell(s.candidateAlias())).append(" | ")
                        .append(Math.round(s.candidateScore() * 100)).append("% | 待确认 |\n");
            }
            sb.append("\n");
        }

        sb.append("## 三、说话人列表\n\n");
        if (detail.speakers().isEmpty()) {
            sb.append("暂无说话人信息。\n\n");
        } else {
            sb.append("| 显示名 | 关联人员/别名 | 识别状态 | 置信度 | 片段数 | 声学特征 | 备注 |\n|---|---|---|---|---|---|---|\n");
            for (MeetingDtos.SpeakerView s : detail.speakers()) {
                sb.append("| ").append(mdCell(s.displayName())).append(" | ")
                        .append(mdCell(personLabel(s))).append(" | ")
                        .append(mdCell(recognitionLabel(s.recognitionStatus()))).append(" | ")
                        .append(Math.round(s.confidence() * 100)).append("% | ")
                        .append(s.segmentCount()).append(" | ")
                        .append(mdCell(featureLabel(s.featureStatus()))).append(" | ")
                        .append(mdCell(s.personNotes())).append(" |\n");
            }
            sb.append("\n");
        }

        sb.append("## 四、按说话人整理的会议发言原文\n\n");
        if (detail.speakerGroups().isEmpty()) {
            sb.append("暂无发言内容。\n\n");
        } else {
            for (MeetingDtos.SpeakerGroupView g : detail.speakerGroups()) {
                sb.append("### ").append(g.speakerName());
                if (!safe(g.speakerAlias()).isBlank()) {
                    sb.append("（别名：").append(g.speakerAlias()).append("）");
                }
                sb.append(" · ").append(g.segmentCount()).append(" 段 · ").append(durationLabel(g.totalDurationMs()));
                if ("pending".equals(g.recognitionStatus())) {
                    sb.append(" · **姓名待确认**");
                } else if ("unassigned".equals(g.recognitionStatus())) {
                    sb.append(" · 未关联人员");
                }
                sb.append("\n\n");
                for (MeetingDtos.SegmentView seg : g.segments()) {
                    sb.append("- `").append(seg.beginLabel()).append(" - ").append(seg.endLabel()).append("` ")
                            .append(seg.text());
                    if (!safe(seg.note()).isBlank()) {
                        sb.append("（备注：").append(seg.note()).append("）");
                    }
                    sb.append("\n");
                }
                sb.append("\n");
            }
        }

        sb.append("## 五、按时间顺序的发言原文（带时间戳）\n\n");
        if (detail.segments().isEmpty()) {
            sb.append("暂无发言内容。\n\n");
        } else {
            for (MeetingDtos.SegmentView seg : detail.segments()) {
                sb.append("**[").append(seg.beginLabel()).append(" - ").append(seg.endLabel()).append("] ")
                        .append(seg.speakerName()).append("**：").append(seg.text());
                if (!safe(seg.note()).isBlank()) {
                    sb.append("（备注：").append(seg.note()).append("）");
                }
                if (seg.textEdited()) {
                    sb.append(" `已人工校正`");
                }
                sb.append("\n\n");
            }
        }
        sb.append("\n---\n\n_由慧英语会议录音与转写总结生成；AI 总结内容仅供参考，请核对原文_\n");
        return sb.toString();
    }

    private void appendSummaryMarkdown(StringBuilder sb, MeetingDtos.MeetingSummaryView summary) {
        if (summary == null) {
            sb.append("尚未生成会议总结。\n\n");
            return;
        }
        sb.append("> ").append(summary.aiGenerated() ? "AI 生成会议总结" : "本地规则整理（非 AI 生成）").append("\n\n");
        if (!safe(summary.summary()).isBlank()) {
            sb.append("### 摘要\n\n").append(summary.summary()).append("\n\n");
        }
        appendList(sb, "关键要点", summary.keyPoints());
        appendList(sb, "明确决定 / 共识", summary.decisions());
        if (summary.actionItems() != null && !summary.actionItems().isEmpty()) {
            sb.append("### 待办事项\n\n| 序号 | 待办事项 | 负责人 | 时间节点 | 优先级 | 依据 |\n|---|---|---|---|---|---|\n");
            int idx = 1;
            for (MeetingDtos.ActionItem item : summary.actionItems()) {
                sb.append("| ").append(idx++).append(" | ").append(mdCell(item.action())).append(" | ")
                        .append(mdCell(item.owner())).append(" | ").append(mdCell(item.dueHint())).append(" | ")
                        .append(mdCell(item.priority())).append(" | ").append(mdCell(item.rationale())).append(" |\n");
            }
            sb.append("\n");
        }
        if (summary.speakerViewpoints() != null && !summary.speakerViewpoints().isEmpty()) {
            sb.append("### 各说话人观点\n\n");
            for (MeetingDtos.SpeakerViewpoint v : summary.speakerViewpoints()) {
                sb.append("- **").append(safe(v.speakerName())).append("**：").append(safe(v.standpoint())).append("\n");
                if (v.keyPoints() != null) {
                    for (String p : v.keyPoints()) {
                        sb.append("  - ").append(p).append("\n");
                    }
                }
            }
            sb.append("\n");
        }
        appendList(sb, "未决问题", summary.openQuestions());
        appendList(sb, "风险提示", summary.risks());
        if (!safe(summary.note()).isBlank()) {
            sb.append("> 说明：").append(summary.note()).append("\n\n");
        }
    }

    private static void appendList(StringBuilder sb, String title, List<String> items) {
        if (items == null || items.isEmpty()) {
            return;
        }
        sb.append("### ").append(title).append("\n\n");
        for (String item : items) {
            sb.append("- ").append(item).append("\n");
        }
        sb.append("\n");
    }

    private static String mdCell(String value) {
        return safe(value).replace("|", "\\|").replace("\n", " ");
    }

    private static List<MeetingDtos.SpeakerView> pendingSpeakers(MeetingDtos.MeetingDetail detail) {
        List<MeetingDtos.SpeakerView> list = new ArrayList<>();
        for (MeetingDtos.SpeakerView s : detail.speakers()) {
            if ("pending".equals(s.recognitionStatus())) {
                list.add(s);
            }
        }
        return list;
    }

    // ------------------------------------------------------------ Word

    private byte[] renderDocx(MeetingDtos.MeetingDetail detail) throws Exception {
        MeetingDtos.MeetingView m = detail.meeting();
        try (XWPFDocument doc = new XWPFDocument(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            addDocTitle(doc, safe(m.title()).isBlank() ? "会议纪要" : m.title());
            for (String line : metaLines(detail)) {
                addMetaLine(doc, "· " + line);
            }

            addHeading(doc, "一、会议总结", 1);
            addSummaryDocx(doc, detail.summary());

            addHeading(doc, "二、待确认的说话人识别结果", 1);
            List<MeetingDtos.SpeakerView> pending = pendingSpeakers(detail);
            if (pending.isEmpty()) {
                addParagraph(doc, "无待确认的说话人识别结果。");
            } else {
                addParagraph(doc, "以下候选尚未确认；确认或改选后将自动保存该说话人的声纹特征。");
                List<String[]> rows = new ArrayList<>();
                for (MeetingDtos.SpeakerView s : pending) {
                    rows.add(new String[]{s.autoLabel(), s.candidateName(), s.candidateAlias(),
                            Math.round(s.candidateScore() * 100) + "%", "待确认"});
                }
                addTable(doc, new String[]{"会议内标签", "候选姓名", "别名", "相似度", "状态"}, rows);
            }

            addHeading(doc, "三、说话人列表", 1);
            if (detail.speakers().isEmpty()) {
                addParagraph(doc, "暂无说话人信息。");
            } else {
                List<String[]> rows = new ArrayList<>();
                for (MeetingDtos.SpeakerView s : detail.speakers()) {
                    rows.add(new String[]{s.displayName(), personLabel(s), recognitionLabel(s.recognitionStatus()),
                            Math.round(s.confidence() * 100) + "%", String.valueOf(s.segmentCount()),
                            featureLabel(s.featureStatus()), s.personNotes()});
                }
                addTable(doc, new String[]{"显示名", "关联人员/别名", "识别状态", "置信度", "片段数", "声学特征", "备注"}, rows);
            }

            addHeading(doc, "四、按说话人整理的会议发言原文", 1);
            if (detail.speakerGroups().isEmpty()) {
                addParagraph(doc, "暂无发言内容。");
            } else {
                for (MeetingDtos.SpeakerGroupView g : detail.speakerGroups()) {
                    StringBuilder head = new StringBuilder(g.speakerName());
                    if (!safe(g.speakerAlias()).isBlank()) {
                        head.append("（别名：").append(g.speakerAlias()).append("）");
                    }
                    head.append(" · ").append(g.segmentCount()).append(" 段 · ").append(durationLabel(g.totalDurationMs()));
                    if ("pending".equals(g.recognitionStatus())) {
                        head.append(" · 姓名待确认");
                    } else if ("unassigned".equals(g.recognitionStatus())) {
                        head.append(" · 未关联人员");
                    }
                    addHeading(doc, head.toString(), 2);
                    for (MeetingDtos.SegmentView seg : g.segments()) {
                        String line = "[" + seg.beginLabel() + " - " + seg.endLabel() + "] " + seg.text();
                        if (!safe(seg.note()).isBlank()) {
                            line += "（备注：" + seg.note() + "）";
                        }
                        addParagraph(doc, line);
                    }
                }
            }

            addHeading(doc, "五、按时间顺序的发言原文（带时间戳）", 1);
            if (detail.segments().isEmpty()) {
                addParagraph(doc, "暂无发言内容。");
            } else {
                for (MeetingDtos.SegmentView seg : detail.segments()) {
                    String line = "[" + seg.beginLabel() + " - " + seg.endLabel() + "] " + seg.speakerName() + "："
                            + seg.text();
                    if (!safe(seg.note()).isBlank()) {
                        line += "（备注：" + seg.note() + "）";
                    }
                    if (seg.textEdited()) {
                        line += "（已人工校正）";
                    }
                    addParagraph(doc, line);
                }
            }
            addMetaLine(doc, "由慧英语会议录音与转写总结生成；AI 总结内容仅供参考，请核对原文。");
            doc.write(out);
            return out.toByteArray();
        }
    }

    private void addSummaryDocx(XWPFDocument doc, MeetingDtos.MeetingSummaryView summary) {
        if (summary == null) {
            addParagraph(doc, "尚未生成会议总结。");
            return;
        }
        addMetaLine(doc, summary.aiGenerated() ? "AI 生成会议总结" : "本地规则整理（非 AI 生成）");
        if (!safe(summary.summary()).isBlank()) {
            addHeading(doc, "摘要", 2);
            addParagraph(doc, summary.summary());
        }
        addDocxList(doc, "关键要点", summary.keyPoints());
        addDocxList(doc, "明确决定 / 共识", summary.decisions());
        if (summary.actionItems() != null && !summary.actionItems().isEmpty()) {
            addHeading(doc, "待办事项", 2);
            List<String[]> rows = new ArrayList<>();
            int idx = 1;
            for (MeetingDtos.ActionItem item : summary.actionItems()) {
                rows.add(new String[]{String.valueOf(idx++), item.action(), item.owner(), item.dueHint(),
                        item.priority(), item.rationale()});
            }
            addTable(doc, new String[]{"序号", "待办事项", "负责人", "时间节点", "优先级", "依据"}, rows);
        }
        if (summary.speakerViewpoints() != null && !summary.speakerViewpoints().isEmpty()) {
            addHeading(doc, "各说话人观点", 2);
            for (MeetingDtos.SpeakerViewpoint v : summary.speakerViewpoints()) {
                addBullet(doc, v.speakerName() + "：" + v.standpoint());
                if (v.keyPoints() != null) {
                    for (String p : v.keyPoints()) {
                        addBullet(doc, "    · " + p);
                    }
                }
            }
        }
        addDocxList(doc, "未决问题", summary.openQuestions());
        addDocxList(doc, "风险提示", summary.risks());
        if (!safe(summary.note()).isBlank()) {
            addMetaLine(doc, "说明：" + summary.note());
        }
    }

    private void addDocxList(XWPFDocument doc, String title, List<String> items) {
        if (items == null || items.isEmpty()) {
            return;
        }
        addHeading(doc, title, 2);
        for (String item : items) {
            addBullet(doc, item);
        }
    }

    private void addDocTitle(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(120);
        XWPFRun run = p.createRun();
        run.setText(text);
        run.setBold(true);
        run.setFontSize(20);
        run.setFontFamily("Microsoft YaHei");
        run.setColor("1F6F5C");
    }

    private void addHeading(XWPFDocument doc, String text, int level) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingBefore(level <= 1 ? 260 : 160);
        p.setSpacingAfter(100);
        XWPFRun run = p.createRun();
        run.setText(text);
        run.setBold(true);
        run.setFontSize(level <= 1 ? 15 : 12);
        run.setFontFamily("Microsoft YaHei");
        run.setColor(level <= 1 ? "1F6F5C" : "1F2A26");
    }

    private void addMetaLine(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(50);
        XWPFRun run = p.createRun();
        run.setText(safe(text));
        run.setFontSize(9);
        run.setFontFamily("Microsoft YaHei");
        run.setColor("6B7A74");
    }

    private void addParagraph(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(80);
        p.setAlignment(org.apache.poi.xwpf.usermodel.ParagraphAlignment.BOTH);
        String clean = safe(text).replace("\r", "");
        String[] parts = clean.split("\n", -1);
        for (int i = 0; i < parts.length; i++) {
            XWPFRun run = p.createRun();
            if (i > 0) {
                run.addBreak();
            }
            run.setText(parts[i]);
            run.setFontSize(10);
            run.setFontFamily("Microsoft YaHei");
            run.setColor("1F2A26");
        }
    }

    private void addBullet(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(40);
        p.setIndentationLeft(260);
        XWPFRun run = p.createRun();
        run.setText("• " + safe(text));
        run.setFontSize(10);
        run.setFontFamily("Microsoft YaHei");
        run.setColor("1F2A26");
    }

    private void addTable(XWPFDocument doc, String[] headers, List<String[]> rows) {
        XWPFTable table = doc.createTable(1, headers.length);
        table.setWidth("100%");
        XWPFTableRow head = table.getRow(0);
        for (int i = 0; i < headers.length; i++) {
            setCell(head.getCell(i), headers[i], true);
        }
        for (String[] row : rows) {
            XWPFTableRow tr = table.createRow();
            for (int i = 0; i < headers.length; i++) {
                setCell(tr.getCell(i), i < row.length ? row[i] : "", false);
            }
        }
        XWPFParagraph spacer = doc.createParagraph();
        spacer.setSpacingAfter(60);
    }

    private void setCell(XWPFTableCell cell, String text, boolean header) {
        cell.setVerticalAlignment(XWPFTableCell.XWPFVertAlign.CENTER);
        String value = safe(text).replaceAll("\\s+", " ").trim();
        if (value.length() > 600) {
            value = value.substring(0, 600) + "…";
        }
        XWPFParagraph p = cell.getParagraphs().isEmpty() ? cell.addParagraph() : cell.getParagraphs().get(0);
        XWPFRun run = p.createRun();
        run.setText(value);
        run.setFontSize(9);
        run.setBold(header);
        run.setFontFamily("Microsoft YaHei");
        if (header) {
            run.setColor("1F6F5C");
        }
    }

    // ------------------------------------------------------------ Excel

    private byte[] renderXlsx(MeetingDtos.MeetingDetail detail) throws Exception {
        MeetingDtos.MeetingView m = detail.meeting();
        try (XSSFWorkbook wb = new XSSFWorkbook(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            Styles s = new Styles(wb);

            XSSFSheet overview = wb.createSheet("概览");
            int r = 0;
            r = kv(overview, s, r, "会议标题", m.title());
            r = kv(overview, s, r, "会议时间", formatTime(m.createdAt()));
            r = kv(overview, s, r, "音频时长", durationLabel(m.durationMs()));
            r = kv(overview, s, r, "来源", sourceLabel(m.source()));
            r = kv(overview, s, r, "音频文件", m.fileName());
            r = kv(overview, s, r, "文件大小", String.format(Locale.ROOT, "%.2f MB", m.fileSize() / 1024.0 / 1024.0));
            r = kv(overview, s, r, "存储位置", "oss".equals(m.storageProvider())
                    ? "阿里云 OSS / " + safe(m.bucket()) + " / " + safe(m.objectKey()) : "本地调试存储");
            r = kv(overview, s, r, "转写服务", m.asrProvider());
            r = kv(overview, s, r, "说话人数", String.valueOf(m.speakerCount()));
            r = kv(overview, s, r, "发言片段数", String.valueOf(m.segmentCount()));
            r = kv(overview, s, r, "待确认说话人数", String.valueOf(detail.pendingSpeakerCount()));
            r = kv(overview, s, r, "总结状态", m.summaryStatus());
            if (!safe(m.errorMessage()).isBlank()) {
                kv(overview, s, r, "转写提示", m.errorMessage());
            }
            overview.setColumnWidth(0, 22 * 256);
            overview.setColumnWidth(1, 90 * 256);

            XSSFSheet sum = wb.createSheet("会议总结");
            int sr = 0;
            sr = kv(sum, s, sr, "生成方式", detail.summary() == null ? "未生成"
                    : (detail.summary().aiGenerated() ? "AI 生成" : "本地规则整理（非 AI 生成）"));
            if (detail.summary() != null) {
                MeetingDtos.MeetingSummaryView sv = detail.summary();
                sr = kv(sum, s, sr, "摘要", sv.summary());
                sr = section(sum, s, sr, "关键要点");
                sr = lines(sum, s, sr, sv.keyPoints());
                sr = section(sum, s, sr, "明确决定 / 共识");
                sr = lines(sum, s, sr, sv.decisions());
                sr = section(sum, s, sr, "待办事项");
                sr = header(sum, s, sr, new String[]{"序号", "待办事项", "负责人", "时间节点", "优先级", "依据"});
                int idx = 1;
                if (sv.actionItems() != null) {
                    for (MeetingDtos.ActionItem item : sv.actionItems()) {
                        sr = row(sum, s, sr, new String[]{String.valueOf(idx++), item.action(), item.owner(),
                                item.dueHint(), item.priority(), item.rationale()}, false);
                    }
                }
                sr = section(sum, s, sr, "各说话人观点");
                if (sv.speakerViewpoints() != null) {
                    for (MeetingDtos.SpeakerViewpoint v : sv.speakerViewpoints()) {
                        sr = row(sum, s, sr, new String[]{v.speakerName(), v.standpoint()}, false);
                        if (v.keyPoints() != null) {
                            for (String p : v.keyPoints()) {
                                sr = row(sum, s, sr, new String[]{"", "· " + p}, false);
                            }
                        }
                    }
                }
                sr = section(sum, s, sr, "未决问题");
                sr = lines(sum, s, sr, sv.openQuestions());
                sr = section(sum, s, sr, "风险提示");
                sr = lines(sum, s, sr, sv.risks());
                if (!safe(sv.note()).isBlank()) {
                    kv(sum, s, sr, "说明", sv.note());
                }
            }
            sum.setColumnWidth(0, 28 * 256);
            sum.setColumnWidth(1, 50 * 256);
            sum.setColumnWidth(2, 14 * 256);
            sum.setColumnWidth(3, 14 * 256);
            sum.setColumnWidth(4, 10 * 256);
            sum.setColumnWidth(5, 40 * 256);

            XSSFSheet speakers = wb.createSheet("说话人识别");
            int pr = header(speakers, s, 0, new String[]{"会议内标签", "显示名", "关联人员", "别名", "识别状态",
                    "置信度", "候选姓名", "候选相似度", "片段数", "有效语音时长(秒)", "声学特征", "备注/原因"});
            for (MeetingDtos.SpeakerView sv : detail.speakers()) {
                pr = row(speakers, s, pr, new String[]{sv.autoLabel(), sv.displayName(),
                        sv.personId() == null ? "" : sv.displayName(), sv.personAlias(),
                        recognitionLabel(sv.recognitionStatus()),
                        Math.round(sv.confidence() * 100) + "%", sv.candidateName(),
                        sv.candidateScore() > 0 ? Math.round(sv.candidateScore() * 100) + "%" : "",
                        String.valueOf(sv.segmentCount()), String.valueOf(sv.featureDurationMs() / 1000),
                        featureLabel(sv.featureStatus()),
                        safe(sv.featureReason()).isBlank() ? sv.personNotes() : sv.featureReason()}, false);
            }
            int[] speakerWidths = {14, 16, 16, 18, 22, 10, 16, 12, 8, 14, 16, 36};
            setWidths(speakers, speakerWidths);

            XSSFSheet timeline = wb.createSheet("发言原文(时间顺序)");
            int tr = header(timeline, s, 0, new String[]{"序号", "开始", "结束", "说话人", "关联人员", "识别状态",
                    "原文", "人工备注", "已人工校正"});
            int seq = 1;
            for (MeetingDtos.SegmentView seg : detail.segments()) {
                tr = row(timeline, s, tr, new String[]{String.valueOf(seq++), seg.beginLabel(), seg.endLabel(),
                        seg.speakerName(), personLabel(speakerOf(detail, seg.speakerId())), recognitionLabel(seg.recognitionStatus()),
                        seg.text(), seg.note(), seg.textEdited() ? "是" : ""}, false);
            }
            setWidths(timeline, new int[]{8, 10, 10, 16, 18, 20, 80, 30, 12});

            XSSFSheet grouped = wb.createSheet("按说话人整理");
            int gr = header(grouped, s, 0, new String[]{"说话人", "关联人员/别名", "识别状态", "开始", "结束", "原文", "人工备注"});
            for (MeetingDtos.SpeakerGroupView g : detail.speakerGroups()) {
                for (MeetingDtos.SegmentView seg : g.segments()) {
                    MeetingDtos.SpeakerView sv = speakerOf(detail, g.speakerId());
                    gr = row(grouped, s, gr, new String[]{g.speakerName(), sv == null ? "" : personLabel(sv),
                            recognitionLabel(g.recognitionStatus()), seg.beginLabel(), seg.endLabel(),
                            seg.text(), seg.note()}, false);
                }
            }
            setWidths(grouped, new int[]{16, 20, 20, 10, 10, 80, 30});

            wb.write(out);
            return out.toByteArray();
        }
    }

    private static MeetingDtos.SpeakerView speakerOf(MeetingDtos.MeetingDetail detail, Long speakerId) {
        if (speakerId == null) {
            return null;
        }
        for (MeetingDtos.SpeakerView s : detail.speakers()) {
            if (speakerId.equals(s.id())) {
                return s;
            }
        }
        return null;
    }

    private static void setWidths(XSSFSheet sheet, int[] widths) {
        for (int i = 0; i < widths.length; i++) {
            sheet.setColumnWidth(i, Math.min(255, widths[i]) * 256);
        }
    }

    private int kv(XSSFSheet sheet, Styles s, int rowIdx, String key, String value) {
        Row row = sheet.createRow(rowIdx);
        Cell k = row.createCell(0);
        k.setCellValue(safe(key));
        k.setCellStyle(s.key);
        Cell v = row.createCell(1);
        v.setCellValue(safe(value));
        v.setCellStyle(s.wrap);
        return rowIdx + 1;
    }

    private int section(XSSFSheet sheet, Styles s, int rowIdx, String title) {
        Row row = sheet.createRow(rowIdx == 0 ? 0 : rowIdx + 1);
        Cell cell = row.createCell(0);
        cell.setCellValue(title);
        cell.setCellStyle(s.section);
        return row.getRowNum() + 1;
    }

    private int lines(XSSFSheet sheet, Styles s, int rowIdx, List<String> lines) {
        if (lines == null || lines.isEmpty()) {
            return rowIdx;
        }
        int r = rowIdx;
        int idx = 1;
        for (String line : lines) {
            Row row = sheet.createRow(r++);
            Cell n = row.createCell(0);
            n.setCellValue(String.valueOf(idx++));
            n.setCellStyle(s.cell);
            Cell c = row.createCell(1);
            c.setCellValue(safe(line));
            c.setCellStyle(s.wrap);
        }
        return r;
    }

    private int header(XSSFSheet sheet, Styles s, int rowIdx, String[] headers) {
        Row row = sheet.createRow(rowIdx);
        for (int i = 0; i < headers.length; i++) {
            Cell cell = row.createCell(i);
            cell.setCellValue(headers[i]);
            cell.setCellStyle(s.header);
        }
        return rowIdx + 1;
    }

    private int row(XSSFSheet sheet, Styles s, int rowIdx, String[] values, boolean header) {
        Row row = sheet.createRow(rowIdx);
        for (int i = 0; i < values.length; i++) {
            Cell cell = row.createCell(i);
            String text = safe(values[i]);
            if (text.length() > CELL_MAX_CHARS) {
                text = text.substring(0, CELL_MAX_CHARS);
            }
            cell.setCellValue(text);
            cell.setCellStyle(header ? s.header : s.wrap);
        }
        return rowIdx + 1;
    }

    private static final class Styles {
        final CellStyle header;
        final CellStyle key;
        final CellStyle wrap;
        final CellStyle cell;
        final CellStyle section;

        Styles(XSSFWorkbook wb) {
            Font bold = wb.createFont();
            bold.setBold(true);
            bold.setColor(IndexedColors.WHITE.getIndex());
            header = wb.createCellStyle();
            header.setFont(bold);
            header.setFillForegroundColor(IndexedColors.DARK_TEAL.getIndex());
            header.setFillPattern(FillPatternType.SOLID_FOREGROUND);
            header.setVerticalAlignment(VerticalAlignment.CENTER);
            header.setWrapText(true);
            applyBorders(header);

            Font keyFont = wb.createFont();
            keyFont.setBold(true);
            key = wb.createCellStyle();
            key.setFont(keyFont);
            key.setWrapText(true);
            key.setVerticalAlignment(VerticalAlignment.TOP);
            applyBorders(key);

            wrap = wb.createCellStyle();
            wrap.setWrapText(true);
            wrap.setVerticalAlignment(VerticalAlignment.TOP);
            applyBorders(wrap);

            cell = wb.createCellStyle();
            cell.setVerticalAlignment(VerticalAlignment.TOP);
            applyBorders(cell);

            Font sectionFont = wb.createFont();
            sectionFont.setBold(true);
            sectionFont.setColor(IndexedColors.DARK_TEAL.getIndex());
            section = wb.createCellStyle();
            section.setFont(sectionFont);
        }

        private static void applyBorders(CellStyle style) {
            style.setBorderTop(BorderStyle.THIN);
            style.setBorderBottom(BorderStyle.THIN);
            style.setBorderLeft(BorderStyle.THIN);
            style.setBorderRight(BorderStyle.THIN);
        }
    }
}
