package com.hx.huixienglish.application.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.WorkspaceDtos;
import com.hx.huixienglish.application.port.LlmClient;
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
 * AI 工作台分析：整理重点、提炼关键点、补充增强、推理、结论与可执行方案。
 * 优先调用已配置的大模型（严格 JSON 输出）；模型不可用或解析失败时降级为本地规则整理，保证功能可用。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class WorkspaceAiService {

    private static final int MAX_TARGET_CHARS = 14000;
    private static final int MAX_CONTEXT_CHARS = 9000;
    private static final int CHUNK_SIZE = 6000;
    private static final int MAX_CHUNKS = 4;
    private static final Set<String> MODES = Set.of("organize", "summary", "deep");

    private final AiChatService aiChatService;
    private final QuotaService quotaService;
    private final LlmClient llmClient;
    private final AiUsageMapper usageMapper;
    private final ObjectMapper objectMapper;

    public WorkspaceDtos.AnalysisView analyze(Long userId, String rawMode, String targetLabel,
                                              String targetContent, String context) {
        String mode = normalizeMode(rawMode);
        String target = targetContent == null ? "" : targetContent.trim();
        if (target.isEmpty()) {
            return fallback(mode, target, context, "内容为空，无法分析");
        }
        AiProvider provider = aiChatService.selectProvider(null);
        String apiKey = provider == null ? "" : aiChatService.decryptKey(provider);
        if (provider == null || !Boolean.TRUE.equals(provider.getIsEnabled())
                || apiKey == null || apiKey.isBlank()) {
            return fallback(mode, target, context, "当前未配置可用 AI 模型，已使用本地规则整理");
        }
        // 额度不足属于业务提示，直接向上抛出；模型上游异常则降级
        quotaService.ensureTokenAvailable(userId);

        long start = System.currentTimeMillis();
        int[] tokens = new int[2];
        try {
            String material = target;
            if (target.length() > MAX_TARGET_CHARS) {
                String condensed = condense(provider, apiKey, target, tokens);
                material = condensed.isBlank() ? clip(target, MAX_TARGET_CHARS) : condensed;
            }
            List<LlmClient.ChatMessage> messages = buildMessages(mode, targetLabel, material,
                    clip(context == null ? "" : context.trim(), MAX_CONTEXT_CHARS));
            int providerMax = provider.getMaxTokens() == null ? 3600 : provider.getMaxTokens();
            int maxTokens = Math.max(1600, Math.min(providerMax, 3600));
            LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                    0.35, maxTokens, messages, 60);
            LlmClient.LlmResult result = llmClient.test(call);
            tokens[0] += Math.max(0, result.promptTokens());
            tokens[1] += Math.max(0, result.completionTokens());
            int durationMs = (int) (System.currentTimeMillis() - start);
            WorkspaceDtos.AnalysisView parsed = parseAnalysis(result.content(), mode);
            if (parsed == null) {
                settleQuietly(userId, tokens);
                recordUsage(userId, provider, tokens[0], tokens[1], durationMs, false, "PARSE_FAILED", mode);
                return fallback(mode, target, context, "AI 返回格式异常，已使用本地规则整理");
            }
            settleQuietly(userId, tokens);
            recordUsage(userId, provider, tokens[0], tokens[1], durationMs, true, "", mode);
            return parsed;
        } catch (Exception e) {
            log.warn("workspace analyze failed mode={} targetLen={}", mode, target.length(), e);
            int durationMs = (int) (System.currentTimeMillis() - start);
            settleQuietly(userId, tokens);
            recordUsage(userId, provider, tokens[0], tokens[1], durationMs, false, "UPSTREAM_ERROR", mode);
            return fallback(mode, target, context, "AI 服务暂时不可用，已使用本地规则整理");
        }
    }

    public static String normalizeMode(String rawMode) {
        if (rawMode == null) {
            return "deep";
        }
        String mode = rawMode.trim().toLowerCase(Locale.ROOT);
        return MODES.contains(mode) ? mode : "deep";
    }

    // ------------------------------------------------------------ 长文本压缩

    private String condense(AiProvider provider, String apiKey, String content, int[] tokens) {
        List<String> chunks = splitChunks(content, CHUNK_SIZE, MAX_CHUNKS);
        StringBuilder briefs = new StringBuilder();
        int providerMax = provider.getMaxTokens() == null ? 900 : provider.getMaxTokens();
        int maxTokens = Math.max(500, Math.min(providerMax, 900));
        for (int i = 0; i < chunks.size(); i++) {
            try {
                List<LlmClient.ChatMessage> messages = List.of(
                        new LlmClient.ChatMessage("system",
                                "你是文本整理助手。请把材料压缩为不超过 500 字的中文要点笔记，保留人名、数字、时间、事实、结论与待办；不要编造，不要输出 markdown 或额外说明。"),
                        new LlmClient.ChatMessage("user",
                                "材料片段 " + (i + 1) + "/" + chunks.size() + "：\n" + chunks.get(i)));
                LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                        0.2, maxTokens, messages, 45);
                LlmClient.LlmResult result = llmClient.test(call);
                tokens[0] += Math.max(0, result.promptTokens());
                tokens[1] += Math.max(0, result.completionTokens());
                String brief = result.content() == null ? "" : result.content().trim();
                if (!brief.isEmpty()) {
                    briefs.append("【片段 ").append(i + 1).append("】\n").append(brief).append('\n');
                }
            } catch (Exception e) {
                log.warn("workspace condense chunk failed index={}", i, e);
            }
        }
        return clip(briefs.toString().trim(), MAX_TARGET_CHARS);
    }

    private List<String> splitChunks(String text, int size, int maxChunks) {
        List<String> chunks = new ArrayList<>();
        int start = 0;
        while (start < text.length() && chunks.size() < maxChunks) {
            int end = Math.min(text.length(), start + size);
            if (end < text.length()) {
                int cut = text.lastIndexOf('\n', end);
                if (cut > start + size / 2) {
                    end = cut;
                }
            }
            chunks.add(text.substring(start, end));
            start = end;
        }
        return chunks;
    }

    // ------------------------------------------------------------ 提示词与解析

    private List<LlmClient.ChatMessage> buildMessages(String mode, String label, String material, String context) {
        String system = "你是资深知识管理与项目推进顾问，擅长把语音记录、项目想法、事项和长文档整理成可执行结论。"
                + "请基于“目标内容”和“关联上下文”完成：\n"
                + "1. summary：用简体中文概括核心内容；\n"
                + "2. keyPoints：提炼关键点，尽量保留事实、数据、时间、人物、决策；\n"
                + "3. highlights：摘出最值得关注的重点/亮点/风险点；\n"
                + "4. enhancement：补充增强内容，包括缺失信息、风险提醒、可补强的论据或建议；\n"
                + "5. inferences：基于已有信息做谨慎推理，明确标注“推断”；\n"
                + "6. conclusion：给出明确结论；\n"
                + "7. actionPlan：可执行方案，每条包含 action（具体动作）、priority（高/中/低）、dueHint（建议时间）、rationale（原因）。\n"
                + "要求：仅使用简体中文；忠于材料，不得编造未出现的事实、数字或来源；上下文只作关联参考，若与目标内容冲突以目标内容为准。"
                + "输出保持精简：keyPoints 3-6 条、highlights 2-4 条、inferences 2-3 条、actionPlan 2-4 条，每条不超过 60 字，总长度控制在 1000 字以内。"
                + "只输出一个合法 JSON 对象，不要 Markdown 代码块、不要解释或前后缀。JSON 结构："
                + "{\"summary\":\"...\",\"keyPoints\":[\"...\"],\"highlights\":[\"...\"],\"enhancement\":\"...\","
                + "\"inferences\":[\"...\"],\"conclusion\":\"...\","
                + "\"actionPlan\":[{\"action\":\"...\",\"priority\":\"高\",\"dueHint\":\"...\",\"rationale\":\"...\"}]}";
        String modeInstruction = switch (mode) {
            case "summary" -> "本次为【重点摘要】：summary 控制在 120 字以内；keyPoints 3-4 条；highlights 2 条；"
                    + "enhancement 用 1 句话指出可补充的信息；inferences 1-2 条；conclusion 1 句话；actionPlan 2-3 条。";
            case "organize" -> "本次为【内容整理】：先理清材料结构与重点，再给出关键点、增强建议和后续动作；"
                    + "keyPoints 4-6 条；highlights 2-4 条；inferences 2-3 条；actionPlan 2-4 条。";
            default -> "本次为【深度分析】：在整理重点、提炼关键点的基础上，充分补充增强、做审慎推理，"
                    + "给出明确结论与可执行方案；keyPoints 4-6 条；highlights 3-4 条；inferences 2-3 条；actionPlan 3-4 条。";
        };
        String user = "【目标】" + (label == null || label.isBlank() ? "工作台内容" : label)
                + "\n【分析模式】" + modeInstruction
                + "\n【目标内容】\n" + material
                + "\n【关联上下文】\n" + (context == null || context.isBlank() ? "（无）" : context);
        return List.of(new LlmClient.ChatMessage("system", system), new LlmClient.ChatMessage("user", user));
    }

    private WorkspaceDtos.AnalysisView parseAnalysis(String content, String mode) {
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
            String summary = cleanText(root.path("summary").asText(""), 800);
            List<String> keyPoints = readStringList(root.path("keyPoints"), 8, 320);
            List<String> highlights = readStringList(root.path("highlights"), 6, 320);
            String enhancement = cleanText(root.path("enhancement").asText(""), 900);
            List<String> inferences = readStringList(root.path("inferences"), 5, 320);
            String conclusion = cleanText(root.path("conclusion").asText(""), 600);
            List<WorkspaceDtos.ActionItem> actionPlan = readActions(root.path("actionPlan"));
            if (summary.isEmpty() && keyPoints.isEmpty() && conclusion.isEmpty() && actionPlan.isEmpty()) {
                return null;
            }
            if (summary.isEmpty()) {
                summary = conclusion.isEmpty() ? (keyPoints.isEmpty() ? "" : keyPoints.get(0)) : conclusion;
            }
            if (conclusion.isEmpty()) {
                conclusion = summary;
            }
            return new WorkspaceDtos.AnalysisView(mode, summary, keyPoints, highlights, enhancement,
                    inferences, conclusion, actionPlan, true);
        } catch (Exception e) {
            log.warn("parse workspace analysis failed len={} head={} error={}", text.length(),
                    clip(text, 160), e.getMessage());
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
            String value = item.isTextual() ? cleanText(item.asText(""), maxLen)
                    : cleanText(item.path("text").asText(item.path("content").asText("")), maxLen);
            if (!value.isEmpty() && seen.add(value)) {
                list.add(value);
            }
        }
        return list;
    }

    private List<WorkspaceDtos.ActionItem> readActions(JsonNode node) {
        List<WorkspaceDtos.ActionItem> list = new ArrayList<>();
        if (node == null || !node.isArray()) {
            return list;
        }
        for (JsonNode item : node) {
            if (list.size() >= 6) {
                break;
            }
            String action;
            String priority;
            String dueHint;
            String rationale;
            if (item.isTextual()) {
                action = cleanText(item.asText(""), 220);
                priority = "中";
                dueHint = "";
                rationale = "";
            } else {
                action = cleanText(item.path("action").asText(item.path("task").asText(item.path("title").asText(""))), 220);
                priority = normalizePriority(item.path("priority").asText("中"));
                dueHint = cleanText(item.path("dueHint").asText(item.path("due").asText("")), 80);
                rationale = cleanText(item.path("rationale").asText(item.path("reason").asText("")), 200);
            }
            if (!action.isEmpty()) {
                list.add(new WorkspaceDtos.ActionItem(action, priority, dueHint, rationale));
            }
        }
        return list;
    }

    private String normalizePriority(String raw) {
        String value = raw == null ? "" : raw.trim().toLowerCase(Locale.ROOT);
        if (value.contains("高") || value.contains("high") || value.contains("p0") || value.contains("紧急")) {
            return "高";
        }
        if (value.contains("低") || value.contains("low") || value.contains("p2")) {
            return "低";
        }
        return "中";
    }

    // ------------------------------------------------------------ 本地规则降级

    private WorkspaceDtos.AnalysisView fallback(String mode, String target, String context, String reason) {
        String text = target == null ? "" : target.trim();
        List<String> sentences = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        if (!text.isEmpty()) {
            for (String segment : text.split("(?<=[。！？!?；;\\n])")) {
                String s = cleanText(segment, 160);
                if (s.length() >= 6 && seen.add(s)) {
                    sentences.add(s);
                }
                if (sentences.size() >= 30) {
                    break;
                }
            }
            if (sentences.isEmpty()) {
                String clipped = cleanText(text, 160);
                if (!clipped.isEmpty()) {
                    sentences.add(clipped);
                }
            }
        }
        int pointLimit = "summary".equals(mode) ? 4 : ("organize".equals(mode) ? 6 : 7);
        List<String> keyPoints = new ArrayList<>();
        for (String s : sentences) {
            if (keyPoints.size() >= pointLimit) {
                break;
            }
            keyPoints.add(s);
        }
        List<String> highlights = new ArrayList<>();
        String[] keywords = {"关键", "重要", "必须", "决定", "结论", "风险", "目标", "计划", "需要", "问题", "机会", "优先", "截止", "负责人"};
        for (String s : sentences) {
            if (highlights.size() >= 4) {
                break;
            }
            for (String kw : keywords) {
                if (s.contains(kw)) {
                    highlights.add(s);
                    break;
                }
            }
        }
        if (highlights.isEmpty()) {
            for (String point : keyPoints) {
                if (highlights.size() >= 3) {
                    break;
                }
                highlights.add(point);
            }
        }
        String summary;
        if (keyPoints.isEmpty()) {
            summary = reason;
        } else {
            StringBuilder sb = new StringBuilder();
            int limit = "summary".equals(mode) ? 2 : 3;
            for (int i = 0; i < Math.min(limit, keyPoints.size()); i++) {
                if (i > 0) {
                    sb.append("；");
                }
                sb.append(keyPoints.get(i));
            }
            summary = clip(sb.toString(), "summary".equals(mode) ? 180 : 260);
        }
        StringBuilder enhancement = new StringBuilder();
        if (reason != null && !reason.isBlank()) {
            enhancement.append(reason).append("。");
        }
        enhancement.append("建议补充关键时间节点、负责人与验收标准，对缺少依据的判断标注待确认");
        if (context != null && !context.isBlank()) {
            enhancement.append("，并与关联上下文中的既有记录交叉核对，避免重复或冲突");
        }
        enhancement.append("。");

        List<String> inferences = new ArrayList<>();
        if (context != null && !context.isBlank()) {
            inferences.add("该内容与关联上下文存在延续关系，可作为后续追加记录的背景依据（推断）。");
        }
        if (!keyPoints.isEmpty()) {
            inferences.add("从现有信息看，首要关注点可能与「" + clip(keyPoints.get(0), 48) + "」相关（推断）。");
        }
        inferences.add("若后续信息印证关键点，建议优先推进高优先级行动项（推断）。");
        if ("summary".equals(mode) && inferences.size() > 2) {
            inferences = new ArrayList<>(inferences.subList(0, 2));
        }

        List<WorkspaceDtos.ActionItem> actions = new ArrayList<>();
        int actionLimit = "summary".equals(mode) ? 2 : 4;
        for (int i = 0; i < keyPoints.size() && actions.size() < actionLimit; i++) {
            String point = keyPoints.get(i);
            String priority = i == 0 ? "高" : (i == 1 ? "中" : "低");
            String dueHint = i == 0 ? "24 小时内" : (i == 1 ? "本周内" : "两周内");
            actions.add(new WorkspaceDtos.ActionItem("跟进并落实：" + clip(point, 100), priority, dueHint, "来自关键点整理"));
        }
        if (actions.isEmpty()) {
            actions.add(new WorkspaceDtos.ActionItem("补充记录细节并明确下一步", "高", "今天", "当前信息不足，需要先补全材料"));
        }
        String conclusion = "共整理出 " + keyPoints.size() + " 条关键点。建议先确认关键信息，再按行动方案从高优先级项开始推进。";
        if (!keyPoints.isEmpty()) {
            conclusion = "围绕「" + clip(keyPoints.get(0), 60) + "」，建议优先确认并推进高优先级行动项。";
        }
        return new WorkspaceDtos.AnalysisView(mode, summary, keyPoints, highlights, enhancement.toString(),
                inferences, conclusion, actions, false);
    }

    private String cleanText(String raw, int maxLen) {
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

    private void settleQuietly(Long userId, int[] tokens) {
        long total = (long) tokens[0] + tokens[1];
        if (total <= 0) {
            return;
        }
        try {
            quotaService.settleTokens(userId, total);
        } catch (Exception e) {
            log.warn("workspace settle tokens failed userId={}", userId, e);
        }
    }

    private void recordUsage(Long userId, AiProvider provider, int promptTokens, int completionTokens,
                             int durationMs, boolean ok, String errorCode, String mode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(userId);
            usage.setProviderId(provider.getId());
            usage.setModelName(provider.getModelName());
            usage.setRequestId("");
            usage.setUsageScene("workspace_" + mode);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setItemCount(ok ? 1 : 0);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record workspace usage failed", e);
        }
    }
}
