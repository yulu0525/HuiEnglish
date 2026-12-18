package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.PracticeDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.entity.PracticeRecord;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import com.hx.huixienglish.domain.mapper.PracticeRecordMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * AI 造句批改：用户用目标词写一个英文句子，AI 按语法 / 搭配 / 用词 / 语域逐项批改并给出更地道版本。
 * 非流式结构化返回；记录 hx_practice_record 与 hx_ai_usage（usage_scene=practice_evaluate）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class PracticeService {

    private static final String USAGE_SCENE = "practice_evaluate";
    private static final String PRACTICE_TYPE = "sentence_make";
    private static final Pattern WORD_RE = Pattern.compile("^[A-Za-z][A-Za-z' -]{0,39}$");
    private static final Set<String> ISSUE_TYPES = Set.of(
            "grammar", "collocation", "word_choice", "spelling", "register", "completeness", "other");
    private static final int MAX_ATTEMPTS = 2;

    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final PracticeRecordMapper practiceRecordMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final ObjectMapper objectMapper;

    public PracticeDtos.EvaluateResponse evaluate(Long userId, PracticeDtos.EvaluateRequest req) {
        if (req == null) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "请求不能为空");
        }
        String word = normalizeWord(req.word());
        String sentence = normalizeSentence(req.sentence());
        String gloss = clip(req.gloss() == null ? "" : req.gloss().trim(), 120);
        String sceneKey = clip(req.sceneKey() == null ? "" : req.sceneKey().trim(), 64);

        AiProvider provider = selectProvider();
        if (provider == null) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED);
        }
        if (!Boolean.TRUE.equals(provider.getIsEnabled())) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_DISABLED);
        }
        String apiKey = decryptKey(provider);
        if (apiKey.isBlank()) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED, "所选模型尚未配置 API Key");
        }
        quotaService.ensureTokenAvailable(userId);

        int providerMax = provider.getMaxTokens() == null ? 1200 : provider.getMaxTokens();
        int maxTokens = Math.max(800, Math.min(providerMax, 1600));
        List<LlmClient.ChatMessage> messages = buildMessages(word, gloss, sceneKey, sentence);
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.3, maxTokens, messages, 45);

        long start = System.currentTimeMillis();
        int promptTokens = 0;
        int completionTokens = 0;
        ParsedFeedback parsed = null;
        Exception lastError = null;
        for (int attempt = 0; attempt < MAX_ATTEMPTS && parsed == null; attempt++) {
            try {
                LlmClient.LlmResult result = llmClient.test(call);
                promptTokens += Math.max(0, result.promptTokens());
                completionTokens += Math.max(0, result.completionTokens());
                parsed = parseFeedback(result.content(), sentence);
            } catch (Exception e) {
                lastError = e;
                log.warn("practice evaluate attempt failed word={} attempt={}", word, attempt + 1, e);
            }
        }
        int durationMs = (int) (System.currentTimeMillis() - start);

        if (parsed == null) {
            long usedTokens = (long) promptTokens + completionTokens;
            if (usedTokens > 0) {
                try {
                    quotaService.settleTokens(userId, usedTokens);
                } catch (Exception e) {
                    log.warn("settle practice tokens failed userId={}", userId, e);
                }
            }
            recordUsage(userId, provider, promptTokens, completionTokens, durationMs, false,
                    String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            log.warn("practice evaluate failed word={} providerId={} error={}", word, provider.getId(),
                    lastError == null ? "" : lastError.getMessage());
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "AI 批改暂时不可用，请稍后重试");
        }

        quotaService.settleTokens(userId, (long) promptTokens + completionTokens);
        recordUsage(userId, provider, promptTokens, completionTokens, durationMs, true, "");
        Long recordId = saveRecord(userId, provider, word, sceneKey, sentence, parsed, durationMs);
        return new PracticeDtos.EvaluateResponse(recordId, parsed.usedWord(), parsed.intentOk(), parsed.score(),
                parsed.passed(), parsed.betterVersion(), parsed.comment(), parsed.issues());
    }

    // ------------------------------------------------------------ 提示词与解析

    private List<LlmClient.ChatMessage> buildMessages(String word, String gloss, String sceneKey, String sentence) {
        String system = "You are a strict but encouraging English writing coach for Chinese learners (CET-4/6 level). "
                + "The student writes ONE English sentence using the target word. Check whether the target word is used "
                + "correctly and naturally, and check grammar, collocation, word choice and register. "
                + "Reply with ONLY one compact JSON object; no markdown, no explanations, no extra keys. "
                + "Schema: {\"usedWord\":true,\"intentOk\":true,\"score\":4,\"betterVersion\":\"...\","
                + "\"comment\":\"...\",\"issues\":[{\"type\":\"grammar\",\"span\":\"...\","
                + "\"suggestion\":\"...\",\"note\":\"...\"}]}. "
                + "Rules: score is an integer from 1 to 5 (5 excellent; 4 good with small improvements; "
                + "3 understandable but with clear errors; 2 hard to understand; 1 unusable). "
                + "issues has at most 3 items; type must be one of grammar, collocation, word_choice, spelling, "
                + "register, completeness, other. If the sentence is correct and natural, issues must be an empty array. "
                + "betterVersion rewrites the student sentence into one natural, correct English sentence and keeps the "
                + "intended meaning. comment is 1-2 sentences in Simplified Chinese: praise first, then point out the "
                + "single most important improvement. note is a short Chinese explanation. usedWord is true only when "
                + "the target word is used with a correct meaning and form. intentOk is true when the meaning is understandable.";
        String user = "Target word: " + word
                + "\nChinese meaning: " + (gloss.isEmpty() ? "无" : gloss)
                + "\nScene: " + (sceneKey.isEmpty() ? "通用" : sceneKey)
                + "\nStudent sentence: " + sentence;
        return List.of(new LlmClient.ChatMessage("system", system),
                new LlmClient.ChatMessage("user", user));
    }

    private ParsedFeedback parseFeedback(String content, String originalSentence) {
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
            throw new IllegalStateException("no json object in model output");
        }
        try {
            JsonNode root = objectMapper.readTree(text.substring(open, close + 1));
            boolean usedWord = root.path("usedWord").asBoolean(true);
            boolean intentOk = root.path("intentOk").asBoolean(true);
            int score = root.path("score").asInt(3);
            score = Math.max(1, Math.min(5, score));
            if (!usedWord && score > 3) {
                score = 3;
            }
            String betterVersion = clean(root.path("betterVersion").asText(""));
            if (betterVersion.isEmpty()) {
                betterVersion = originalSentence;
            }
            betterVersion = clip(betterVersion, 500);
            String comment = clean(root.path("comment").asText(""));
            if (comment.isEmpty()) {
                comment = score >= 4 ? "表达不错，继续保持。" : "意思已经表达出来，可以按建议再改一改。";
            }
            comment = clip(comment, 300);

            List<PracticeDtos.Issue> issues = new ArrayList<>();
            JsonNode arr = root.path("issues");
            if (arr.isArray()) {
                for (JsonNode node : arr) {
                    if (issues.size() >= 3) {
                        break;
                    }
                    if (!node.isObject()) {
                        continue;
                    }
                    String type = clean(node.path("type").asText("other")).toLowerCase();
                    if (!ISSUE_TYPES.contains(type)) {
                        type = "other";
                    }
                    String span = clip(clean(node.path("span").asText("")), 80);
                    String suggestion = clip(clean(node.path("suggestion").asText("")), 120);
                    String note = clip(clean(node.path("note").asText("")), 160);
                    if (span.isEmpty() && suggestion.isEmpty() && note.isEmpty()) {
                        continue;
                    }
                    issues.add(new PracticeDtos.Issue(type, span, suggestion, note));
                }
            }
            return new ParsedFeedback(usedWord, intentOk, score, score >= 3, betterVersion, comment, issues);
        } catch (Exception e) {
            throw new IllegalStateException("parse practice feedback failed: " + e.getMessage(), e);
        }
    }

    private String clean(String raw) {
        if (raw == null) {
            return "";
        }
        String text = raw.trim().replaceAll("\\s+", " ");
        if (text.startsWith("\"") && text.endsWith("\"") && text.length() > 2) {
            text = text.substring(1, text.length() - 1).trim();
        }
        return text;
    }

    private String clip(String value, int maxLen) {
        if (value == null) {
            return "";
        }
        String text = value.trim();
        return text.length() <= maxLen ? text : text.substring(0, maxLen);
    }

    // ------------------------------------------------------------ 校验与数据落库

    private String normalizeWord(String rawWord) {
        if (rawWord == null || rawWord.isBlank()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "缺少目标词");
        }
        String word = rawWord.trim();
        if (!WORD_RE.matcher(word).matches()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "目标词需为英文单词或短语");
        }
        return word;
    }

    private String normalizeSentence(String rawSentence) {
        if (rawSentence == null || rawSentence.isBlank()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "请先写一个英文句子");
        }
        String sentence = rawSentence.trim();
        if (sentence.length() < 2) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "句子太短了，至少写一个完整的英文句子");
        }
        if (sentence.length() > 500) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "句子不能超过 500 个字符");
        }
        return sentence;
    }

    private Long saveRecord(Long userId, AiProvider provider, String word, String sceneKey, String sentence,
                            ParsedFeedback parsed, int durationMs) {
        try {
            PracticeRecord record = new PracticeRecord();
            record.setUserId(userId);
            record.setPracticeType(PRACTICE_TYPE);
            record.setWordId(null);
            record.setWord(word);
            record.setSceneKey(sceneKey);
            record.setPromptText(clip("用单词 " + word + " 写一个英文句子", 600));
            record.setUserAnswer(sentence);
            Map<String, Object> feedback = new LinkedHashMap<>();
            feedback.put("usedWord", parsed.usedWord());
            feedback.put("intentOk", parsed.intentOk());
            feedback.put("score", parsed.score());
            feedback.put("passed", parsed.passed());
            feedback.put("betterVersion", parsed.betterVersion());
            feedback.put("comment", parsed.comment());
            feedback.put("issues", parsed.issues());
            record.setFeedbackJson(objectMapper.writeValueAsString(feedback));
            record.setScore(parsed.score());
            record.setIntentOk(parsed.intentOk() ? 1 : 0);
            record.setPassed(parsed.passed() ? 1 : 0);
            record.setProviderId(provider.getId());
            record.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
            record.setDurationMs(durationMs);
            record.setCreatedAt(LocalDateTime.now());
            practiceRecordMapper.insert(record);
            return record.getId();
        } catch (Exception e) {
            log.warn("save practice record failed userId={}", userId, e);
            return null;
        }
    }

    private AiProvider selectProvider() {
        List<AiProvider> list = providerMapper.selectList(new LambdaQueryWrapper<AiProvider>()
                .eq(AiProvider::getIsEnabled, true)
                .orderByDesc(AiProvider::getIsDefault)
                .orderByDesc(AiProvider::getId)
                .last("LIMIT 1"));
        return list.isEmpty() ? null : list.get(0);
    }

    private String decryptKey(AiProvider provider) {
        if (provider.getKeyCipher() == null || provider.getKeyCipher().isBlank()) {
            return "";
        }
        try {
            String plain = cipherProvider.decrypt(provider.getKeyCipher());
            return plain == null ? "" : plain;
        } catch (Exception e) {
            log.warn("decrypt provider key failed providerId={}", provider.getId());
            return "";
        }
    }

    private void recordUsage(Long userId, AiProvider provider, int promptTokens, int completionTokens,
                             int durationMs, boolean ok, String errorCode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(userId);
            usage.setProviderId(provider.getId());
            usage.setModelName(provider.getModelName());
            usage.setRequestId("");
            usage.setUsageScene(USAGE_SCENE);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setItemCount(ok ? 1 : 0);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record practice usage failed", e);
        }
    }

    private record ParsedFeedback(boolean usedWord, boolean intentOk, int score, boolean passed,
                                  String betterVersion, String comment, List<PracticeDtos.Issue> issues) {
    }
}
