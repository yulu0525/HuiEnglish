package com.hx.huixienglish.application.service;

import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import lombok.extern.slf4j.Slf4j;
import org.apache.pdfbox.Loader;
import org.apache.pdfbox.pdmodel.PDDocument;
import org.apache.pdfbox.text.PDFTextStripper;
import org.apache.poi.ss.usermodel.Cell;
import org.apache.poi.ss.usermodel.DataFormatter;
import org.apache.poi.ss.usermodel.Row;
import org.apache.poi.ss.usermodel.Sheet;
import org.apache.poi.ss.usermodel.Workbook;
import org.apache.poi.ss.usermodel.WorkbookFactory;
import org.apache.poi.xslf.usermodel.XMLSlideShow;
import org.apache.poi.xslf.usermodel.XSLFShape;
import org.apache.poi.xslf.usermodel.XSLFSlide;
import org.apache.poi.xslf.usermodel.XSLFTextShape;
import org.apache.poi.xwpf.usermodel.XWPFDocument;
import org.apache.poi.xwpf.usermodel.XWPFParagraph;
import org.apache.poi.xwpf.usermodel.XWPFTable;
import org.apache.poi.xwpf.usermodel.XWPFTableCell;
import org.apache.poi.xwpf.usermodel.XWPFTableRow;
import org.springframework.stereotype.Component;

import java.io.ByteArrayInputStream;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

/**
 * 从上传文件中提取可分析文本：txt/md/csv/json 等纯文本、docx、xlsx/xls、pptx、pdf。
 */
@Slf4j
@Component
public class WorkspaceFileExtractor {

    public static final int MAX_FILE_BYTES = 8 * 1024 * 1024;
    public static final int MAX_TEXT_CHARS = 60000;
    private static final int MAX_RAW_CHARS = 240000;

    public record ExtractedFile(String text, String kind) {
    }

    public ExtractedFile extract(String fileName, byte[] bytes) {
        if (bytes == null || bytes.length == 0) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "文件内容为空");
        }
        if (bytes.length > MAX_FILE_BYTES) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "文件不能超过 8MB");
        }
        String ext = extension(fileName);
        String raw;
        try {
            switch (ext) {
                case "docx" -> raw = extractDocx(bytes);
                case "xlsx", "xls" -> raw = extractWorkbook(bytes);
                case "pptx" -> raw = extractPptx(bytes);
                case "pdf" -> raw = extractPdf(bytes);
                case "txt", "md", "markdown", "csv", "tsv", "json", "xml", "html", "htm", "log", "yaml", "yml" ->
                        raw = decodeText(bytes);
                default -> raw = looksText(bytes) ? decodeText(bytes) : "";
            }
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.warn("extract file failed name={} ext={}", fileName, ext, e);
            throw new BusinessException(ErrorCode.PARAM_INVALID, "文件解析失败，请确认文件未加密且格式正确");
        }
        String text = normalize(raw);
        if (text.isBlank()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID,
                    "未能从文件中提取到文本，请上传 txt/md/csv/docx/xlsx/pptx/pdf 等可读取文本的文件");
        }
        if (text.length() > MAX_TEXT_CHARS) {
            text = text.substring(0, MAX_TEXT_CHARS) + "\n\n（文件较长，已截取前 " + MAX_TEXT_CHARS + " 字符用于整理分析）";
        }
        return new ExtractedFile(text, ext);
    }

    private String extension(String fileName) {
        if (fileName == null) {
            return "";
        }
        int dot = fileName.lastIndexOf('.');
        if (dot < 0 || dot == fileName.length() - 1) {
            return "";
        }
        return fileName.substring(dot + 1).trim().toLowerCase(Locale.ROOT);
    }

    private String extractDocx(byte[] bytes) throws Exception {
        StringBuilder sb = new StringBuilder();
        try (XWPFDocument doc = new XWPFDocument(new ByteArrayInputStream(bytes))) {
            for (XWPFParagraph p : doc.getParagraphs()) {
                String line = p.getText();
                if (line != null && !line.isBlank()) {
                    sb.append(line.trim()).append('\n');
                }
            }
            for (XWPFTable table : doc.getTables()) {
                for (XWPFTableRow row : table.getRows()) {
                    StringBuilder rowText = new StringBuilder();
                    for (XWPFTableCell cell : row.getTableCells()) {
                        String cellText = cell.getText();
                        if (cellText != null && !cellText.isBlank()) {
                            if (rowText.length() > 0) {
                                rowText.append(" | ");
                            }
                            rowText.append(cellText.trim().replace('\n', ' '));
                        }
                    }
                    if (rowText.length() > 0) {
                        sb.append(rowText).append('\n');
                    }
                }
            }
        }
        return sb.toString();
    }

    private String extractWorkbook(byte[] bytes) throws Exception {
        StringBuilder sb = new StringBuilder();
        DataFormatter formatter = new DataFormatter(Locale.CHINA);
        try (Workbook workbook = WorkbookFactory.create(new ByteArrayInputStream(bytes))) {
            for (int i = 0; i < workbook.getNumberOfSheets(); i++) {
                Sheet sheet = workbook.getSheetAt(i);
                String sheetName = sheet.getSheetName();
                StringBuilder sheetText = new StringBuilder();
                int lastRow = Math.min(sheet.getLastRowNum(), 5000);
                for (int r = 0; r <= lastRow; r++) {
                    Row row = sheet.getRow(r);
                    if (row == null) {
                        continue;
                    }
                    StringBuilder line = new StringBuilder();
                    short lastCell = row.getLastCellNum();
                    for (int c = 0; c < lastCell; c++) {
                        Cell cell = row.getCell(c, Row.MissingCellPolicy.RETURN_BLANK_AS_NULL);
                        String value = cell == null ? "" : formatter.formatCellValue(cell).trim();
                        if (value.isEmpty()) {
                            continue;
                        }
                        if (line.length() > 0) {
                            line.append(" | ");
                        }
                        line.append(value);
                    }
                    if (line.length() > 0) {
                        sheetText.append(line).append('\n');
                    }
                    if (sb.length() + sheetText.length() > MAX_RAW_CHARS) {
                        break;
                    }
                }
                if (sheetText.length() > 0) {
                    sb.append("## 工作表：").append(sheetName).append('\n').append(sheetText).append('\n');
                }
            }
        }
        return sb.toString();
    }

    private String extractPptx(byte[] bytes) throws Exception {
        StringBuilder sb = new StringBuilder();
        try (XMLSlideShow ppt = new XMLSlideShow(new ByteArrayInputStream(bytes))) {
            int page = 1;
            for (XSLFSlide slide : ppt.getSlides()) {
                sb.append("## 第 ").append(page++).append(" 页\n");
                for (XSLFShape shape : slide.getShapes()) {
                    if (shape instanceof XSLFTextShape textShape) {
                        String text = textShape.getText();
                        if (text != null && !text.isBlank()) {
                            sb.append(text.trim()).append('\n');
                        }
                    }
                }
            }
        }
        return sb.toString();
    }

    private String extractPdf(byte[] bytes) throws Exception {
        try (PDDocument doc = Loader.loadPDF(bytes)) {
            if (doc.isEncrypted()) {
                throw new BusinessException(ErrorCode.PARAM_INVALID, "暂不支持加密 PDF，请解除密码后再上传");
            }
            PDFTextStripper stripper = new PDFTextStripper();
            stripper.setSortByPosition(true);
            return stripper.getText(doc);
        }
    }

    private String decodeText(byte[] bytes) {
        String utf8 = new String(bytes, StandardCharsets.UTF_8);
        long bad = utf8.chars().filter(ch -> ch == '\uFFFD').count();
        if (bad > 0 && bad * 100 > Math.max(1, utf8.length())) {
            try {
                return new String(bytes, Charset.forName("GB18030"));
            } catch (Exception ignored) {
                return utf8;
            }
        }
        return utf8;
    }

    private boolean looksText(byte[] bytes) {
        int len = Math.min(bytes.length, 4096);
        int suspicious = 0;
        for (int i = 0; i < len; i++) {
            int b = bytes[i] & 0xFF;
            if (b == 0) {
                suspicious += 4;
            } else if (b < 9 || (b > 13 && b < 32)) {
                suspicious++;
            }
        }
        return suspicious * 20 < len;
    }

    private String normalize(String raw) {
        if (raw == null) {
            return "";
        }
        String text = raw.replace("\uFEFF", "")
                .replace("\r\n", "\n")
                .replace('\r', '\n')
                .replace("\u0000", "");
        text = text.replaceAll("[ \\t]+\\n", "\n");
        text = text.replaceAll("\\n{3,}", "\n\n");
        return text.trim();
    }
}
