package com.hx.huixienglish.application.service;

import com.hx.huixienglish.application.dto.WorkspaceDtos;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.extern.slf4j.Slf4j;
import org.apache.poi.ss.usermodel.BorderStyle;
import org.apache.poi.ss.usermodel.CellStyle;
import org.apache.poi.ss.usermodel.Font;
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
 * AI 工作台导出：Markdown / Word(.docx) / Excel(.xlsx)。
 * 统一由 ExportDoc 中间结构渲染，记录、主题、项目共用一套版式。
 */
@Slf4j
@Service
public class WorkspaceExportService {

    private static final int CELL_MAX_CHARS = 30000;
    private static final DateTimeFormatter TIME_FMT = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm");
    private static final DateTimeFormatter FILE_TIME_FMT = DateTimeFormatter.ofPattern("yyyyMMdd_HHmmss");

    public record Entry(String heading, String meta, String content, WorkspaceDtos.AnalysisView analysis) {
    }

    public record ExportDoc(String title, String subtitle, List<String> meta, String body,
                            WorkspaceDtos.AnalysisView analysis, List<Entry> entries) {
    }

    public record ExportFile(byte[] data, String fileName, String contentType, String format) {
    }

    public ExportFile export(ExportDoc doc, String rawFormat) {
        String format = normalizeFormat(rawFormat);
        byte[] data;
        String contentType;
        try {
            switch (format) {
                case "md" -> {
                    data = renderMarkdown(doc).getBytes(StandardCharsets.UTF_8);
                    contentType = "text/markdown; charset=UTF-8";
                }
                case "docx" -> {
                    data = renderDocx(doc);
                    contentType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
                }
                default -> {
                    data = renderXlsx(doc);
                    contentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
                }
            }
        } catch (Exception e) {
            log.error("export workspace doc failed format={} title={}", format, doc.title(), e);
            throw new BusinessException(ErrorCode.SYSTEM_ERROR, "导出失败，请稍后重试");
        }
        String fileName = safeFileName(doc.title(), format);
        return new ExportFile(data, fileName, contentType, format);
    }

    public static String normalizeFormat(String rawFormat) {
        String f = rawFormat == null ? "md" : rawFormat.trim().toLowerCase(Locale.ROOT);
        return switch (f) {
            case "md", "markdown" -> "md";
            case "docx", "word" -> "docx";
            case "xlsx", "excel" -> "xlsx";
            default -> throw new BusinessException(ErrorCode.PARAM_INVALID, "不支持的导出格式，仅支持 md / docx / xlsx");
        };
    }

    public static String typeLabel(String type) {
        if (type == null) {
            return "记录";
        }
        return switch (type) {
            case "daily_task" -> "日常事务";
            case "project_idea" -> "项目想法";
            case "item" -> "事项";
            case "file" -> "文件资料";
            default -> "记录";
        };
    }

    public static String formatTime(LocalDateTime time) {
        return time == null ? "" : TIME_FMT.format(time);
    }

    private String safeFileName(String title, String format) {
        String base = title == null || title.isBlank() ? "AI工作台" : title.trim();
        base = base.replaceAll("[\\\\/:*?\"<>|\\r\\n]+", "_").replaceAll("\\s+", " ");
        if (base.length() > 40) {
            base = base.substring(0, 40);
        }
        return base + "_" + FILE_TIME_FMT.format(LocalDateTime.now()) + "." + format;
    }

    // ------------------------------------------------------------ Markdown

    private String renderMarkdown(ExportDoc doc) {
        StringBuilder sb = new StringBuilder();
        sb.append("# ").append(orDefault(doc.title(), "AI 工作台导出")).append("\n\n");
        if (!isBlank(doc.subtitle())) {
            sb.append("> ").append(doc.subtitle()).append("\n\n");
        }
        if (doc.meta() != null && !doc.meta().isEmpty()) {
            for (String meta : doc.meta()) {
                if (!isBlank(meta)) {
                    sb.append("- ").append(meta).append("\n");
                }
            }
            sb.append("\n");
        }
        if (!isBlank(doc.body())) {
            sb.append("## 正文 / 说明\n\n").append(doc.body().trim()).append("\n\n");
        }
        if (doc.analysis() != null) {
            appendAnalysisMarkdown(sb, doc.analysis(), "##");
        }
        if (doc.entries() != null && !doc.entries().isEmpty()) {
            sb.append("## 记录明细\n\n");
            for (Entry entry : doc.entries()) {
                sb.append("### ").append(orDefault(entry.heading(), "记录")).append("\n\n");
                if (!isBlank(entry.meta())) {
                    sb.append("*").append(entry.meta()).append("*\n\n");
                }
                if (!isBlank(entry.content())) {
                    sb.append(entry.content().trim()).append("\n\n");
                }
                if (entry.analysis() != null) {
                    appendAnalysisMarkdown(sb, entry.analysis(), "####");
                }
                sb.append("---\n\n");
            }
        }
        sb.append("\n_由慧英语 AI 工作台生成_\n");
        return sb.toString();
    }

    private void appendAnalysisMarkdown(StringBuilder sb, WorkspaceDtos.AnalysisView a, String prefix) {
        sb.append(prefix).append(" AI 分析");
        sb.append(a.aiGenerated() ? "（AI 生成）" : "（本地规则整理）").append("\n\n");
        if (!isBlank(a.summary())) {
            sb.append(prefix).append("# 摘要\n\n").append(a.summary()).append("\n\n");
        }
        if (a.keyPoints() != null && !a.keyPoints().isEmpty()) {
            sb.append(prefix).append("# 关键点\n\n");
            for (String point : a.keyPoints()) {
                sb.append("- ").append(point).append("\n");
            }
            sb.append("\n");
        }
        if (a.highlights() != null && !a.highlights().isEmpty()) {
            sb.append(prefix).append("# 重点关注\n\n");
            for (String item : a.highlights()) {
                sb.append("- ").append(item).append("\n");
            }
            sb.append("\n");
        }
        if (!isBlank(a.enhancement())) {
            sb.append(prefix).append("# 补充增强\n\n").append(a.enhancement()).append("\n\n");
        }
        if (a.inferences() != null && !a.inferences().isEmpty()) {
            sb.append(prefix).append("# 推理判断\n\n");
            for (String item : a.inferences()) {
                sb.append("- ").append(item).append("\n");
            }
            sb.append("\n");
        }
        if (!isBlank(a.conclusion())) {
            sb.append(prefix).append("# 结论\n\n").append(a.conclusion()).append("\n\n");
        }
        if (a.actionPlan() != null && !a.actionPlan().isEmpty()) {
            sb.append(prefix).append("# 可执行方案\n\n");
            sb.append("| 序号 | 行动 | 优先级 | 建议时间 | 原因 |\n|---|---|---|---|---|\n");
            int idx = 1;
            for (WorkspaceDtos.ActionItem action : a.actionPlan()) {
                sb.append("| ").append(idx++).append(" | ").append(tableCell(action.action())).append(" | ")
                        .append(tableCell(action.priority())).append(" | ").append(tableCell(action.dueHint()))
                        .append(" | ").append(tableCell(action.rationale())).append(" |\n");
            }
            sb.append("\n");
        }
    }

    private String tableCell(String value) {
        return value == null ? "" : value.replace("|", "\\|").replace("\n", " ");
    }

    // ------------------------------------------------------------ Word

    private byte[] renderDocx(ExportDoc doc) throws Exception {
        try (XWPFDocument wb = new XWPFDocument(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            addTitle(wb, orDefault(doc.title(), "AI 工作台导出"));
            if (!isBlank(doc.subtitle())) {
                addMetaLine(wb, doc.subtitle());
            }
            if (doc.meta() != null) {
                for (String meta : doc.meta()) {
                    if (!isBlank(meta)) {
                        addMetaLine(wb, "· " + meta);
                    }
                }
            }
            if (!isBlank(doc.body())) {
                addHeading(wb, "正文 / 说明", 1);
                addMultiline(wb, doc.body());
            }
            if (doc.analysis() != null) {
                addAnalysisDocx(wb, doc.analysis(), 1);
            }
            if (doc.entries() != null && !doc.entries().isEmpty()) {
                addHeading(wb, "记录明细", 1);
                for (Entry entry : doc.entries()) {
                    addHeading(wb, orDefault(entry.heading(), "记录"), 2);
                    if (!isBlank(entry.meta())) {
                        addMetaLine(wb, entry.meta());
                    }
                    if (!isBlank(entry.content())) {
                        addMultiline(wb, entry.content());
                    }
                    if (entry.analysis() != null) {
                        addAnalysisDocx(wb, entry.analysis(), 2);
                    }
                    addDivider(wb);
                }
            }
            addMetaLine(wb, "由慧英语 AI 工作台生成");
            wb.write(out);
            return out.toByteArray();
        }
    }

    private void addTitle(XWPFDocument doc, String text) {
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
        p.setSpacingBefore(level <= 1 ? 240 : 160);
        p.setSpacingAfter(100);
        XWPFRun run = p.createRun();
        run.setText(text);
        run.setBold(true);
        run.setFontSize(level <= 1 ? 15 : 13);
        run.setFontFamily("Microsoft YaHei");
        run.setColor(level <= 1 ? "1F6F5C" : "1F2A26");
    }

    private void addMetaLine(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(60);
        XWPFRun run = p.createRun();
        run.setText(text == null ? "" : text);
        run.setFontSize(9);
        run.setFontFamily("Microsoft YaHei");
        run.setColor("6B7A74");
    }

    private void addMultiline(XWPFDocument doc, String text) {
        if (text == null) {
            return;
        }
        String normalized = text.replace("\r\n", "\n").replace('\r', '\n');
        for (String line : normalized.split("\n")) {
            XWPFParagraph p = doc.createParagraph();
            p.setSpacingAfter(60);
            p.setSpacingBetween(1.25);
            XWPFRun run = p.createRun();
            run.setText(line);
            run.setFontSize(10);
            run.setFontFamily("Microsoft YaHei");
            run.setColor("1F2A26");
        }
    }

    private void addBullet(XWPFDocument doc, String text) {
        XWPFParagraph p = doc.createParagraph();
        p.setIndentationLeft(360);
        p.setSpacingAfter(50);
        XWPFRun run = p.createRun();
        run.setText("• " + (text == null ? "" : text));
        run.setFontSize(10);
        run.setFontFamily("Microsoft YaHei");
        run.setColor("1F2A26");
    }

    private void addDivider(XWPFDocument doc) {
        XWPFParagraph p = doc.createParagraph();
        p.setSpacingAfter(120);
        XWPFRun run = p.createRun();
        run.setText("———————————————————————————");
        run.setFontSize(8);
        run.setColor("D8D0C2");
    }

    private void addAnalysisDocx(XWPFDocument doc, WorkspaceDtos.AnalysisView a, int level) {
        addHeading(doc, "AI 分析" + (a.aiGenerated() ? "（AI 生成）" : "（本地规则整理）"), level);
        if (!isBlank(a.summary())) {
            addHeading(doc, "摘要", level + 1);
            addMultiline(doc, a.summary());
        }
        if (a.keyPoints() != null && !a.keyPoints().isEmpty()) {
            addHeading(doc, "关键点", level + 1);
            for (String point : a.keyPoints()) {
                addBullet(doc, point);
            }
        }
        if (a.highlights() != null && !a.highlights().isEmpty()) {
            addHeading(doc, "重点关注", level + 1);
            for (String item : a.highlights()) {
                addBullet(doc, item);
            }
        }
        if (!isBlank(a.enhancement())) {
            addHeading(doc, "补充增强", level + 1);
            addMultiline(doc, a.enhancement());
        }
        if (a.inferences() != null && !a.inferences().isEmpty()) {
            addHeading(doc, "推理判断", level + 1);
            for (String item : a.inferences()) {
                addBullet(doc, item);
            }
        }
        if (!isBlank(a.conclusion())) {
            addHeading(doc, "结论", level + 1);
            addMultiline(doc, a.conclusion());
        }
        if (a.actionPlan() != null && !a.actionPlan().isEmpty()) {
            addHeading(doc, "可执行方案", level + 1);
            int rows = a.actionPlan().size() + 1;
            XWPFTable table = doc.createTable(rows, 5);
            String[] headers = {"序号", "行动", "优先级", "建议时间", "原因"};
            for (int c = 0; c < headers.length; c++) {
                setCell(table.getRow(0).getCell(c), headers[c], true);
            }
            int idx = 0;
            for (WorkspaceDtos.ActionItem action : a.actionPlan()) {
                idx++;
                XWPFTableRow row = table.getRow(idx);
                setCell(row.getCell(0), String.valueOf(idx), false);
                setCell(row.getCell(1), action.action(), false);
                setCell(row.getCell(2), action.priority(), false);
                setCell(row.getCell(3), action.dueHint(), false);
                setCell(row.getCell(4), action.rationale(), false);
            }
        }
    }

    private void setCell(XWPFTableCell cell, String text, boolean bold) {
        cell.setText(text == null ? "" : text);
        for (XWPFParagraph p : cell.getParagraphs()) {
            for (XWPFRun run : p.getRuns()) {
                run.setFontFamily("Microsoft YaHei");
                run.setFontSize(9);
                run.setBold(bold);
            }
        }
    }

    // ------------------------------------------------------------ Excel

    private byte[] renderXlsx(ExportDoc doc) throws Exception {
        try (XSSFWorkbook wb = new XSSFWorkbook(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            CellStyle headerStyle = createHeaderStyle(wb);
            CellStyle wrapStyle = wb.createCellStyle();
            wrapStyle.setWrapText(true);
            wrapStyle.setVerticalAlignment(VerticalAlignment.TOP);

            XSSFSheet overview = wb.createSheet("概览");
            int r = 0;
            r = writeRow(overview, r, headerStyle, "字段", "内容");
            r = writeRow(overview, r, wrapStyle, "标题", orDefault(doc.title(), ""));
            r = writeRow(overview, r, wrapStyle, "类型", orDefault(doc.subtitle(), ""));
            r = writeRow(overview, r, wrapStyle, "元信息", doc.meta() == null ? "" : String.join("；", doc.meta()));
            int bodyRow = r;
            r = writeRow(overview, r, wrapStyle, "正文 / 说明", safeCell(doc.body()));
            if (!isBlank(doc.body()) && doc.body().length() > CELL_MAX_CHARS) {
                for (String part : splitLongText(doc.body())) {
                    r = writeRow(overview, r, wrapStyle, "正文（续）", safeCell(part));
                }
            }
            overview.setColumnWidth(0, 18 * 256);
            overview.setColumnWidth(1, 100 * 256);
            if (bodyRow > 0) {
                // 保持行可读：长正文换行后由 Excel 自适应
                overview.getRow(bodyRow).setHeight((short) -1);
            }

            XSSFSheet analysisSheet = wb.createSheet("AI分析");
            int ar = 0;
            ar = writeRow(analysisSheet, ar, headerStyle, "模块", "序号", "内容 / 行动", "优先级", "建议时间", "原因 / 说明");
            WorkspaceDtos.AnalysisView a = doc.analysis();
            if (a != null) {
                ar = writeRow(analysisSheet, ar, wrapStyle, "摘要", "", a.summary(), "", "", "");
                if (a.keyPoints() != null) {
                    int i = 1;
                    for (String point : a.keyPoints()) {
                        ar = writeRow(analysisSheet, ar, wrapStyle, "关键点", String.valueOf(i++), point, "", "", "");
                    }
                }
                if (a.highlights() != null) {
                    int i = 1;
                    for (String item : a.highlights()) {
                        ar = writeRow(analysisSheet, ar, wrapStyle, "重点关注", String.valueOf(i++), item, "", "", "");
                    }
                }
                ar = writeRow(analysisSheet, ar, wrapStyle, "补充增强", "", a.enhancement(), "", "", "");
                if (a.inferences() != null) {
                    int i = 1;
                    for (String item : a.inferences()) {
                        ar = writeRow(analysisSheet, ar, wrapStyle, "推理判断", String.valueOf(i++), item, "", "", "");
                    }
                }
                ar = writeRow(analysisSheet, ar, wrapStyle, "结论", "", a.conclusion(), "", "", "");
                if (a.actionPlan() != null) {
                    int i = 1;
                    for (WorkspaceDtos.ActionItem action : a.actionPlan()) {
                        ar = writeRow(analysisSheet, ar, wrapStyle, "可执行方案", String.valueOf(i++), action.action(),
                                action.priority(), action.dueHint(), action.rationale());
                    }
                }
                ar = writeRow(analysisSheet, ar, wrapStyle, "生成方式", "", a.aiGenerated() ? "AI 生成" : "本地规则整理", "", "", "");
            } else {
                ar = writeRow(analysisSheet, ar, wrapStyle, "提示", "", "该内容尚未进行 AI 分析", "", "", "");
            }
            analysisSheet.setColumnWidth(0, 14 * 256);
            analysisSheet.setColumnWidth(1, 8 * 256);
            analysisSheet.setColumnWidth(2, 60 * 256);
            analysisSheet.setColumnWidth(3, 10 * 256);
            analysisSheet.setColumnWidth(4, 16 * 256);
            analysisSheet.setColumnWidth(5, 36 * 256);

            if (doc.entries() != null && !doc.entries().isEmpty()) {
                XSSFSheet detail = wb.createSheet("记录明细");
                int dr = 0;
                dr = writeRow(detail, dr, headerStyle, "序号", "标题", "时间 / 类型", "正文", "AI 摘要", "结论");
                int i = 1;
                for (Entry entry : doc.entries()) {
                    String analysisSummary = entry.analysis() == null ? "" : entry.analysis().summary();
                    String conclusion = entry.analysis() == null ? "" : entry.analysis().conclusion();
                    String content = entry.content() == null ? "" : entry.content();
                    List<String> parts = new ArrayList<>();
                    if (content.length() <= CELL_MAX_CHARS) {
                        parts.add(content);
                    } else {
                        parts.addAll(splitLongText(content));
                    }
                    for (int p = 0; p < parts.size(); p++) {
                        dr = writeRow(detail, dr, wrapStyle, p == 0 ? String.valueOf(i) : "",
                                p == 0 ? entry.heading() : "（续）", p == 0 ? entry.meta() : "",
                                onesafe(parts.get(p)), p == 0 ? analysisSummary : "", p == 0 ? conclusion : "");
                    }
                    i++;
                }
                detail.setColumnWidth(0, 8 * 256);
                detail.setColumnWidth(1, 26 * 256);
                detail.setColumnWidth(2, 20 * 256);
                detail.setColumnWidth(3, 70 * 256);
                detail.setColumnWidth(4, 45 * 256);
                detail.setColumnWidth(5, 35 * 256);
            }

            wb.write(out);
            return out.toByteArray();
        }
    }

    private CellStyle createHeaderStyle(XSSFWorkbook wb) {
        CellStyle style = wb.createCellStyle();
        Font font = wb.createFont();
        font.setBold(true);
        style.setFont(font);
        style.setBorderBottom(BorderStyle.THIN);
        style.setVerticalAlignment(VerticalAlignment.CENTER);
        return style;
    }

    private int writeRow(XSSFSheet sheet, int rowIndex, CellStyle style, String... values) {
        Row row = sheet.createRow(rowIndex);
        for (int c = 0; c < values.length; c++) {
            org.apache.poi.ss.usermodel.Cell cell = row.createCell(c);
            cell.setCellValue(onesafe(values[c]));
            if (style != null) {
                cell.setCellStyle(style);
            }
        }
        return rowIndex + 1;
    }

    private List<String> splitLongText(String text) {
        List<String> parts = new ArrayList<>();
        String value = text == null ? "" : text;
        int index = 0;
        while (index < value.length()) {
            int end = Math.min(value.length(), index + 20000);
            parts.add(value.substring(index, end));
            index = end;
        }
        if (parts.isEmpty()) {
            parts.add("");
        }
        return parts;
    }

    private String onesafe(String value) {
        return value == null ? "" : value;
    }

    private String safeCell(String value) {
        if (value == null) {
            return "";
        }
        return value.length() <= CELL_MAX_CHARS ? value : value.substring(0, CELL_MAX_CHARS - 20) + "\n…（内容较长，已截断）";
    }

    private boolean isBlank(String value) {
        return value == null || value.trim().isEmpty();
    }

    private String orDefault(String value, String fallback) {
        return isBlank(value) ? fallback : value.trim();
    }
}
