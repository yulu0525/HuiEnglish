package com.hx.huixienglish.application.service.meeting;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.MeetingDtos;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.service.AiChatService;
import com.hx.huixienglish.application.service.QuotaService;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * 会议总结：基于「按说话人整理」的带时间戳原文，调用默认大模型输出会议摘要、关键结论、
 * 待办事项（含负责人/时限）、各说话人观点、未决问题与风险；模型不可用或输出异常时降级为本地规则总结。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MeetingSummaryService {

    private static final int MAX_MATERIAL_CHARS = 22000;

    private final AiChatService aiChatService;
    private final QuotaService quotaService;
    private final LlmClient llmClient;
    private final AiUsageMapper usageMapper;
    private final ObjectMapper objectMapper;

    public record SummaryOutcome(MeetingDtos.MeetingSummaryView summary, boolean aiGenerated, String error) {
    }

    public SummaryOutcome generate(Long userId, String title, long durationMs,
                                   List<MeetingDtos.SpeakerGroupView> groups, List<MeetingDtos.SpeakerView> speakers) {
        int totalSegments = 0;
        for (MeetingDtos.SpeakerGroupView g : groups) {
            totalSegments += g.segments().size();
        }
        if (totalSegments == 0) {
            return new SummaryOutcome(emptySummary("本次会议未识别到有效发言内容，无法生成总结。"), false, "");
        }
        AiProvider provider = aiChatService.selectProvider(null);
        String apiKey = provider == null ? "" : aiChatService.decryptKey(provider);
        if (provider == null || !Boolean.TRUE.equals(provider.getIsEnabled()) || apiKey == null || apiKey.isBlank()) {
            return new SummaryOutcome(fallback(title, groups, speakers, "当前未配置可用 AI 模型，已生成本地规则总结"),
                    false, "AI_PROVIDER_NOT_CONFIGURED");
        }
        quotaService.ensureTokenAvailable(userId);

        String material = buildMaterial(title, durationMs, groups);
        long start = System.currentTimeMillis();
        int[] tokens = new int[2];
        try {
            List<LlmClient.ChatMessage> messages = buildMessages(title, material);
            int providerMax = provider.getMaxTokens() == null ? 3600 : provider.getMaxTokens();
            int maxTokens = Math.max(1800, Math.min(providerMax, 3600));
            LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                    0.3, maxTokens, messages, 90);
            LlmClient.LlmResult result = llmClient.test(call);
            tokens[0] = Math.max(0, result.promptTokens());
            tokens[1] = Math.max(0, result.completionTokens());
            long durationMsCall = System.currentTimeMillis() - start;
            MeetingDtos.MeetingSummaryView parsed = parseSummary(result.content(), groups);
            if (parsed == null) {
                settleQuietly(userId, tokens);
                recordUsage(userId, provider, tokens, (int) durationMsCall, false, "PARSE_FAILED");
                return new SummaryOutcome(fallback(title, groups, speakers, "AI 返回格式异常，已生成本地规则总结"),
                        false, "PARSE_FAILED");
            }
            settleQuietly(userId, tokens);
            recordUsage(userId, provider, tokens, (int) durationMsCall, true, "");
            return new SummaryOutcome(parsed, true, "");
        } catch (Exception e) {
            log.warn("meeting summary failed meetingTitle={} segments={} error={}", title, totalSegments, e.getMessage());
            long durationMsCall = System.currentTimeMillis() - start;
            settleQuietly(userId, tokens);
            recordUsage(userId, provider, tokens, (int) durationMsCall, false, "UPSTREAM_ERROR");
            return new SummaryOutcome(fallback(title, groups, speakers, "AI 服务暂时不可用，已生成本地规则总结"),
                    false, "UPSTREAM_ERROR");
        }
    }

    // ------------------------------------------------------------ 提示词与素材

    private String buildMaterial(String title, long durationMs, List<MeetingDtos.SpeakerGroupView> groups) {
        StringBuilder sb = new StringBuilder();
        sb.append("会议标题：").append(title == null || title.isBlank() ? "未命名会议" : title).append('\n');
        sb.append("会议时长：").append(durationLabel(durationMs)).append('\n');
        sb.append("按说话人整理的转写原文（含时间戳，说话人为转写时识别或人工校正后的姓名）：\n");
        for (MeetingDtos.SpeakerGroupView g : groups) {
            sb.append("\n【").append(g.speakerName());
            if (g.speakerAlias() != null && !g.speakerAlias().isBlank()) {
                sb.append("（别名：").append(g.speakerAlias()).append("）");
            }
            if ("pending".equals(g.recognitionStatus())) {
                sb.append("，姓名待确认");
            } else if ("unassigned".equals(g.recognitionStatus())) {
                sb.append("，未关联人员");
            }
            sb.append("】\n");
            for (MeetingDtos.SegmentView seg : g.segments()) {
                sb.append('[').append(seg.beginLabel()).append('-').append(seg.endLabel()).append("] ")
                        .append(seg.text());
                if (seg.note() != null && !seg.note().isBlank()) {
                    sb.append("（人工备注：").append(seg.note()).append("）");
                }
                sb.append('\n');
            }
        }
        String text = sb.toString().trim();
        if (text.length() <= MAX_MATERIAL_CHARS) {
            return text;
        }
        int head = 15000;
        int tail = MAX_MATERIAL_CHARS - head - 80;
        return text.substring(0, head) + "\n……（中间部分因篇幅过长省略）……\n"
                + text.substring(text.length() - Math.max(1000, tail));
    }

    private List<LlmClient.ChatMessage> buildMessages(String title, String material) {
        String system = "你是资深会议记录与项目推进顾问，擅长把会议转写原文整理成准确、可执行的会议纪要与总结。"
                + "请基于给定的按说话人整理的转写原文完成以下输出，仅使用简体中文，忠于原文，不得编造未出现的事实、数字、姓名或承诺；"
                + "说话人姓名未经确认时用原文中的称呼并注明“待确认”；没有提到的待办不要虚构。\n"
                + "输出要求：summary 150-260 字；keyPoints 4-7 条；decisions 0-5 条（只列明确达成的决定/共识，没有则为空数组）；"
                + "actionItems 2-6 条，每条包含 action（具体动作）、owner（负责人姓名，未明确写“待定”）、dueHint（时间节点，未明确写“待定”）、"
                + "priority（高/中/低）、rationale（依据或原因）；speakerViewpoints 为每个主要说话人的观点，包含 speakerName、standpoint（一句话立场）、keyPoints（2-4 条要点）；"
                + "openQuestions 0-5 条；risks 0-4 条。每条内容尽量不超过 70 字，整体控制在 1600 字以内。\n"
                + "只输出一个合法 JSON 对象，不要 Markdown 代码块、不要解释或前后缀。JSON 结构："
                + "{\"summary\":\"...\",\"keyPoints\":[\"...\"],\"decisions\":[\"...\"],"
                + "\"actionItems\":[{\"action\":\"...\",\"owner\":\"...\",\"dueHint\":\"...\",\"priority\":\"高\",\"rationale\":\"...\"}],"
                + "\"speakerViewpoints\":[{\"speakerName\":\"...\",\"standpoint\":\"...\",\"keyPoints\":[\"...\"]}],"
                + "\"openQuestions\":[\"...\"],\"risks\":[\"...\"]}";
        String user = "请为以下会议生成总结：\n\n" + material;
        return List.of(new LlmClient.ChatMessage("system", system), new LlmClient.ChatMessage("user", user));
    }

    // ------------------------------------------------------------ 解析

    private MeetingDtos.MeetingSummaryView parseSummary(String content, List<MeetingDtos.SpeakerGroupView> groups) {
        String text = content == null ? "" : content.trim();
        if (text.startsWith("```")) {
            int firstLine = text.indexOf('\n');
            if (firstLine > 0) {
                text = text.substring(firstLine + 1).trim();
            }
            if (text.endsWith("```")) {
                text = text.substring(0, text.length() - 3).trim();
            }
        }
        int open = text.indexOf('{');
        int close = text.lastIndexOf('}');
        if (open < 0 || close <= open) {
            return null;
        }
        try {
            JsonNode root = objectMapper.readTree(text.substring(open, close + 1));
            if (root == null || !root.isObject()) {
                return null;
            }
            String summary = clean(root.path("summary").asText(""), 900);
            List<String> keyPoints = readStringList(root.path("keyPoints"), 9, 300);
            List<String> decisions = readStringList(root.path("decisions"), 6, 300);
            List<MeetingDtos.ActionItem> actionItems = readActions(root.path("actionItems"));
            List<MeetingDtos.SpeakerViewpoint> viewpoints = readViewpoints(root.path("speakerViewpoints"));
            List<String> openQuestions = readStringList(root.path("openQuestions"), 6, 300);
            List<String> risks = readStringList(root.path("risks"), 5, 300);
            if (summary.isEmpty() && keyPoints.isEmpty() && decisions.isEmpty() && actionItems.isEmpty()) {
                return null;
            }
            if (summary.isEmpty()) {
                summary = keyPoints.isEmpty() ? "已生成会议总结，请查看下方要点。" : keyPoints.get(0);
            }
            if (viewpoints.isEmpty()) {
                viewpoints = basicViewpoints(groups);
            }
            return new MeetingDtos.MeetingSummaryView(summary, keyPoints, decisions, actionItems, viewpoints,
                    openQuestions, risks, true, "", LocalDateTime.now());
        } catch (Exception e) {
            log.warn("parse meeting summary json failed len={} error={}", text.length(), e.getMessage());
            return null;
        }
    }

    private List<String> readStringList(JsonNode node, int maxItems, int maxLen) {
        List<String> list = new ArrayList<>();
        if (node == null || !node.isArray()) {
            return list;
        }
        Set<String> seen = new LinkedHashSet<>();
        for (JsonNode item : node) {
            if (list.size() >= maxItems) {
                break;
            }
            String value = item.isTextual() ? clean(item.asText(""), maxLen)
                    : clean(item.path("text").asText(item.path("content").asText("")), maxLen);
            if (!value.isEmpty() && seen.add(value)) {
                list.add(value);
            }
        }
        return list;
    }

    private List<MeetingDtos.ActionItem> readActions(JsonNode node) {
        List<MeetingDtos.ActionItem> list = new ArrayList<>();
        if (node == null || !node.isArray()) {
            return list;
        }
        for (JsonNode item : node) {
            if (list.size() >= 8) {
                break;
            }
            String action;
            String owner;
            String dueHint;
            String priority;
            String rationale;
            if (item.isTextual()) {
                action = clean(item.asText(""), 240);
                owner = "待定";
                dueHint = "待定";
                priority = "中";
                rationale = "";
            } else {
                action = clean(item.path("action").asText(item.path("task").asText(item.path("title").asText(""))), 240);
                owner = clean(item.path("owner").asText("待定"), 40);
                dueHint = clean(item.path("dueHint").asText(item.path("due").asText("待定")), 60);
                priority = normalizePriority(item.path("priority").asText("中"));
                rationale = clean(item.path("rationale").asText(item.path("reason").asText("")), 200);
            }
            if (action.isEmpty()) {
                continue;
            }
            list.add(new MeetingDtos.ActionItem(action, owner.isEmpty() ? "待定" : owner,
                    dueHint.isEmpty() ? "待定" : dueHint, priority, rationale));
        }
        return list;
    }

    private List<MeetingDtos.SpeakerViewpoint> readViewpoints(JsonNode node) {
        List<MeetingDtos.SpeakerViewpoint> list = new ArrayList<>();
        if (node == null || !node.isArray()) {
            return list;
        }
        for (JsonNode item : node) {
            if (list.size() >= 12) {
                break;
            }
            if (item.isTextual()) {
                continue;
            }
            String name = clean(item.path("speakerName").asText(item.path("name").asText("")), 60);
            String standpoint = clean(item.path("standpoint").asText(item.path("summary").asText("")), 260);
            List<String> points = readStringList(item.path("keyPoints"), 4, 220);
            if (name.isEmpty() && standpoint.isEmpty()) {
                continue;
            }
            list.add(new MeetingDtos.SpeakerViewpoint(name.isEmpty() ? "说话人" : name,
                    standpoint, points));
        }
        return list;
    }

    private static String normalizePriority(String raw) {
        String value = raw == null ? "" : raw.trim().toLowerCase(Locale.ROOT);
        if (value.contains("高") || value.contains("high") || value.contains("p0") || value.contains("紧急")) {
            return "高";
        }
        if (value.contains("低") || value.contains("low") || value.contains("p2")) {
            return "低";
        }
        return "中";
    }

    // ------------------------------------------------------------ 本地降级

    private MeetingDtos.MeetingSummaryView fallback(String title, List<MeetingDtos.SpeakerGroupView> groups,
                                                    List<MeetingDtos.SpeakerView> speakers, String reason) {
        List<String> keyPoints = new ArrayList<>();
        for (MeetingDtos.SpeakerGroupView g : groups) {
            if (g.segments().isEmpty()) {
                continue;
            }
            MeetingDtos.SegmentView first = g.segments().get(0);
            String point = g.speakerName() + "（" + first.beginLabel() + "）：" + clip(first.text(), 90);
            keyPoints.add(point);
            if (keyPoints.size() >= 6) {
                break;
            }
        }
        String summary = "本次会议共 " + Math.max(1, groups.size()) + " 位说话人、"
                + groups.stream().mapToInt(g -> g.segments().size()).sum() + " 段发言。"
                + "当前为本地规则整理：" + (keyPoints.isEmpty() ? "未识别到有效发言。" : keyPoints.get(0));
        List<String> notes = new ArrayList<>();
        notes.add(reason);
        notes.add("本地规则总结仅摘录每位说话人的首段发言，配置可用 AI 模型后可重新生成完整总结");
        List<MeetingDtos.SpeakerViewpoint> viewpoints = basicViewpoints(groups);
        return new MeetingDtos.MeetingSummaryView(clip(summary, 500), keyPoints, List.of(), List.of(), viewpoints,
                List.of(), List.of(), false, String.join("；", notes), LocalDateTime.now());
    }

    private List<MeetingDtos.SpeakerViewpoint> basicViewpoints(List<MeetingDtos.SpeakerGroupView> groups) {
        List<MeetingDtos.SpeakerViewpoint> list = new ArrayList<>();
        for (MeetingDtos.SpeakerGroupView g : groups) {
            if (g.segments().isEmpty()) {
                continue;
            }
            List<String> points = new ArrayList<>();
            for (MeetingDtos.SegmentView seg : g.segments()) {
                points.add("[" + seg.beginLabel() + "] " + clip(seg.text(), 90));
                if (points.size() >= 2) {
                    break;
                }
            }
            String standpoint = clip(g.segments().get(0).text(), 80);
            list.add(new MeetingDtos.SpeakerViewpoint(g.speakerName(), standpoint, points));
        }
        return list;
    }

    private MeetingDtos.MeetingSummaryView emptySummary(String note) {
        return new MeetingDtos.MeetingSummaryView(note, List.of(), List.of(), List.of(), List.of(),
                List.of(), List.of(), false, "未识别到有效发言", LocalDateTime.now());
    }

    // ------------------------------------------------------------ 工具

    private String clean(String raw, int maxLen) {
        if (raw == null) {
            return "";
        }
        String value = raw.replace('\u0000', ' ').replaceAll("\\s+", " ").trim();
        value = value.replaceAll("^[-*•·]\\s+", "");
        return clip(value, maxLen);
    }

    private static String clip(String value, int maxLen) {
        if (value == null) {
            return "";
        }
        String v = value.trim();
        return v.length() <= maxLen ? v : v.substring(0, maxLen) + "…";
    }

    private static String durationLabel(long durationMs) {
        long total = Math.max(0, durationMs / 1000);
        long h = total / 3600;
        long m = (total % 3600) / 60;
        long s = total % 60;
        return h > 0 ? String.format("%d小时%02d分%02d秒", h, m, s) : String.format("%d分%02d秒", m, s);
    }

    private void settleQuietly(Long userId, int[] tokens) {
        long total = (long) tokens[0] + tokens[1];
        if (total <= 0) {
            return;
        }
        try {
            quotaService.settleTokens(userId, total);
        } catch (Exception e) {
            log.warn("meeting summary settle tokens failed userId={}", userId, e);
        }
    }

    private void recordUsage(Long userId, AiProvider provider, int[] tokens, int durationMs, boolean ok, String errorCode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(userId);
            usage.setProviderId(provider.getId());
            usage.setModelName(provider.getModelName());
            usage.setRequestId("");
            usage.setUsageScene("meeting_summary");
            usage.setPromptTokens(tokens[0]);
            usage.setCompletionTokens(tokens[1]);
            usage.setItemCount(ok ? 1 : 0);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record meeting summary usage failed", e);
        }
    }
}
