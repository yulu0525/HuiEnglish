package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.ArticleDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.entity.Article;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import com.hx.huixienglish.domain.mapper.ArticleMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class ArticleService {

    private static final String SCENE_TRANSLATE = "article_translate";

    private final ArticleMapper articleMapper;
    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final ObjectMapper objectMapper;

    // ------------------------------------------------------------ AI 生成落库

    /**
     * AI 文章生成完成后由 AiChatService 调用，将全文按段落持久化到 hx_article。
     */
    public Article saveAiArticle(Long userId, String topic, String cefrLevel, Integer requestedWords,
                                 String content, Long providerId, String modelName) {
        List<String> paragraphs = splitParagraphs(content);
        if (paragraphs.isEmpty()) {
            return null;
        }
        int actualWords = countWords(content);
        LocalDateTime now = LocalDateTime.now();
        Article article = new Article();
        article.setUserId(userId);
        article.setTitle(buildTitle(topic, paragraphs.get(0)));
        article.setTopic(normalizeTopic(topic));
        article.setCefrLevel(normalizeLevel(cefrLevel));
        article.setEstimatedMinutes(Math.max(1, (int) Math.ceil(actualWords / 150.0)));
        article.setWordCount(actualWords);
        article.setContentJson(writeJson(paragraphs));
        article.setTagsJson(null);
        article.setCoverUrl("");
        article.setArticleSource("ai");
        article.setProviderId(providerId);
        article.setModelName(modelName == null ? "" : modelName);
        article.setPromptHash("");
        article.setPinned(false);
        article.setHidden(false);
        article.setCreatedAt(now);
        article.setUpdatedAt(now);
        articleMapper.insert(article);
        return article;
    }

    // ------------------------------------------------------------ 列表与管理

    public List<ArticleDtos.ArticleSummary> list(Long userId, boolean includeHidden) {
        LambdaQueryWrapper<Article> qw = new LambdaQueryWrapper<Article>()
                .and(w -> w.eq(Article::getUserId, userId).or().isNull(Article::getUserId))
                .orderByDesc(Article::getPinned)
                .orderByDesc(Article::getCreatedAt)
                .orderByDesc(Article::getId);
        if (!includeHidden) {
            qw.eq(Article::getHidden, false);
        }
        List<Article> rows = articleMapper.selectList(qw);
        List<ArticleDtos.ArticleSummary> result = new ArrayList<>();
        for (Article a : rows) {
            result.add(toSummary(a));
        }
        return result;
    }

    public ArticleDtos.ArticleDetail detail(Long userId, Long id) {
        Article a = requireAccessible(userId, id);
        return new ArticleDtos.ArticleDetail(
                a.getId(),
                safe(a.getTitle()),
                safe(a.getTopic()),
                safe(a.getCefrLevel()),
                a.getWordCount() == null ? 0 : a.getWordCount(),
                a.getEstimatedMinutes() == null ? 1 : a.getEstimatedMinutes(),
                readParagraphs(a.getContentJson()),
                readParagraphs(a.getTranslationJson()),
                safe(a.getArticleSource()),
                safe(a.getModelName()),
                Boolean.TRUE.equals(a.getPinned()),
                Boolean.TRUE.equals(a.getHidden()),
                a.getCreatedAt(),
                a.getUpdatedAt());
    }

    public ArticleDtos.ArticleSummary update(Long userId, Long id, ArticleDtos.UpdateArticleRequest req) {
        Article a = requireOwned(userId, id);
        if (req.title() != null && !req.title().isBlank()) {
            String title = req.title().trim();
            if (title.length() > 255) {
                title = title.substring(0, 255);
            }
            a.setTitle(title);
        }
        if (req.pinned() != null) {
            a.setPinned(req.pinned());
        }
        if (req.hidden() != null) {
            a.setHidden(req.hidden());
        }
        a.setUpdatedAt(LocalDateTime.now());
        articleMapper.updateById(a);
        return toSummary(a);
    }

    public void delete(Long userId, Long id) {
        requireOwned(userId, id);
        articleMapper.deleteById(id);
    }

    // ------------------------------------------------------------ 全文翻译

    /**
     * 全文中文翻译：优先返回已缓存译文；否则调用当前默认模型非流式翻译并落库。
     */
    public ArticleDtos.TranslateResponse translate(Long userId, Long id) {
        Article a = requireAccessible(userId, id);
        List<String> paragraphs = readParagraphs(a.getContentJson());
        if (paragraphs.isEmpty()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "文章正文为空");
        }
        List<String> cached = readParagraphs(a.getTranslationJson());
        if (!cached.isEmpty()) {
            return new ArticleDtos.TranslateResponse(a.getId(), cached, true, 0, 0);
        }

        AiProvider provider = selectDefaultProvider();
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
        int maxTokens = Math.max(600, Math.min(providerMax, 2400));
        List<LlmClient.ChatMessage> messages = List.of(
                new LlmClient.ChatMessage("system",
                        "You are a professional English-to-Chinese translator for language learners. "
                                + "Translate every paragraph accurately and naturally into Simplified Chinese. "
                                + "Keep names, numbers and paragraph order. Output ONLY a JSON array of strings, "
                                + "one translated paragraph per input paragraph, with the same length and order. "
                                + "No markdown, no explanations."),
                new LlmClient.ChatMessage("user",
                        "把下面 JSON 数组里的每个英文段落翻译为简体中文，返回等长 JSON 字符串数组：\n"
                                + writeJson(paragraphs)));
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.2, maxTokens, messages, 60);
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmResult result = llmClient.test(call);
            List<String> translated = parseTranslation(result.content(), paragraphs.size());
            int durationMs = (int) (System.currentTimeMillis() - start);
            quotaService.settleTokens(userId, (long) result.promptTokens() + result.completionTokens());
            recordUsage(userId, provider, result.promptTokens(), result.completionTokens(), durationMs, true, "");
            a.setTranslationJson(writeJson(translated));
            a.setUpdatedAt(LocalDateTime.now());
            articleMapper.updateById(a);
            return new ArticleDtos.TranslateResponse(a.getId(), translated, false,
                    result.promptTokens(), result.completionTokens());
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(userId, provider, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            throw e;
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("article translate failed articleId={} providerId={}", a.getId(), provider.getId(), e);
            recordUsage(userId, provider, 0, 0, durationMs, false, String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "全文翻译失败，请稍后重试");
        }
    }

    // ------------------------------------------------------------ 内部辅助

    private Article requireAccessible(Long userId, Long id) {
        Article a = articleMapper.selectById(id);
        if (a == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "文章不存在");
        }
        if (a.getUserId() != null && !a.getUserId().equals(userId)) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "文章不存在");
        }
        return a;
    }

    private Article requireOwned(Long userId, Long id) {
        Article a = articleMapper.selectById(id);
        if (a == null || a.getUserId() == null || !a.getUserId().equals(userId)) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "文章不存在或无权操作");
        }
        return a;
    }

    private ArticleDtos.ArticleSummary toSummary(Article a) {
        return new ArticleDtos.ArticleSummary(
                a.getId(),
                safe(a.getTitle()),
                safe(a.getTopic()),
                safe(a.getCefrLevel()),
                a.getWordCount() == null ? 0 : a.getWordCount(),
                a.getEstimatedMinutes() == null ? 1 : a.getEstimatedMinutes(),
                safe(a.getArticleSource()),
                safe(a.getModelName()),
                Boolean.TRUE.equals(a.getPinned()),
                Boolean.TRUE.equals(a.getHidden()),
                !readParagraphs(a.getTranslationJson()).isEmpty(),
                a.getCreatedAt(),
                a.getUpdatedAt());
    }

    private AiProvider selectDefaultProvider() {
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
            usage.setUsageScene(SCENE_TRANSLATE);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record translate usage failed", e);
        }
    }

    private List<String> parseTranslation(String content, int expected) {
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
        int open = text.indexOf('[');
        int close = text.lastIndexOf(']');
        if (open >= 0 && close > open) {
            try {
                JsonNode arr = objectMapper.readTree(text.substring(open, close + 1));
                if (arr != null && arr.isArray() && !arr.isEmpty()) {
                    List<String> list = new ArrayList<>();
                    for (JsonNode node : arr) {
                        list.add(node.isTextual() ? node.asText() : node.toString());
                    }
                    return normalizeCount(list, expected);
                }
            } catch (Exception e) {
                log.debug("parse translation json failed: {}", e.getMessage());
            }
        }
        // 回退：按空行拆分纯文本译文
        String[] parts = text.split("\\n\\s*\\n");
        List<String> fallback = new ArrayList<>();
        for (String part : parts) {
            String s = part == null ? "" : part.trim();
            if (!s.isEmpty()) {
                fallback.add(s);
            }
        }
        if (fallback.isEmpty()) {
            throw new IllegalStateException("empty translation content");
        }
        return normalizeCount(fallback, expected);
    }

    private static List<String> normalizeCount(List<String> list, int expected) {
        if (list.size() == expected) {
            return list;
        }
        if (list.size() > expected) {
            return new ArrayList<>(list.subList(0, expected));
        }
        List<String> out = new ArrayList<>(list);
        while (out.size() < expected) {
            out.add("");
        }
        return out;
    }

    private List<String> splitParagraphs(String content) {
        List<String> out = new ArrayList<>();
        if (content == null) {
            return out;
        }
        String normalized = content.replace("\r\n", "\n").replace('\r', '\n').trim();
        if (normalized.isEmpty()) {
            return out;
        }
        String[] blocks = normalized.split("\\n\\s*\\n");
        for (String block : blocks) {
            String p = block.trim();
            if (p.isEmpty()) {
                continue;
            }
            // 单段内若模型仍按单换行分段，也按行拆开
            String[] lines = p.split("\\n");
            StringBuilder joined = new StringBuilder();
            for (String line : lines) {
                String l = line.trim();
                if (l.isEmpty()) {
                    continue;
                }
                if (joined.length() > 0) {
                    joined.append(' ');
                }
                joined.append(l);
            }
            if (joined.length() > 0) {
                out.add(joined.toString());
            }
        }
        return out;
    }

    private int countWords(String content) {
        if (content == null || content.isBlank()) {
            return 0;
        }
        return (int) Arrays.stream(content.trim().split("\\s+"))
                .filter(s -> !s.isBlank())
                .count();
    }

    private String buildTitle(String topic, String firstParagraph) {
        String base = firstMeaningfulLine(topic);
        if (base.isEmpty()) {
            base = firstParagraph == null ? "" : firstParagraph.trim();
            int dot = base.indexOf('.');
            if (dot > 0) {
                base = base.substring(0, dot);
            }
        }
        base = base.replaceAll("\\s+", " ").trim();
        if (base.length() > 80) {
            base = base.substring(0, 80).trim();
        }
        if (base.isEmpty()) {
            return "Untitled Article";
        }
        return Character.toUpperCase(base.charAt(0)) + base.substring(1);
    }

    /** 多行主题只取首个非空行作为标题，避免把换行和后续内容带入标题 */
    private static String firstMeaningfulLine(String value) {
        if (value == null) {
            return "";
        }
        for (String line : value.split("\\r?\\n")) {
            String trimmed = line.trim();
            if (!trimmed.isEmpty()) {
                return trimmed;
            }
        }
        return "";
    }

    /** 主题允许换行，统一换行符并限制最大 200 字，避免超过 hx_article.topic 列宽 */
    private static String normalizeTopic(String topic) {
        if (topic == null) {
            return "";
        }
        String normalized = topic.replace("\r\n", "\n").replace('\r', '\n').trim();
        return normalized.length() > 200 ? normalized.substring(0, 200).trim() : normalized;
    }

    private static String normalizeLevel(String level) {
        if (level == null || level.isBlank()) {
            return "B1";
        }
        String lv = level.trim().toUpperCase();
        return lv.length() > 8 ? lv.substring(0, 8) : lv;
    }

    private List<String> readParagraphs(String json) {
        if (json == null || json.isBlank()) {
            return new ArrayList<>();
        }
        try {
            List<String> list = objectMapper.readValue(json, new TypeReference<List<String>>() {
            });
            return list == null ? new ArrayList<>() : list;
        } catch (Exception e) {
            return new ArrayList<>();
        }
    }

    private String writeJson(Object value) {
        try {
            return objectMapper.writeValueAsString(value);
        } catch (Exception e) {
            throw new IllegalStateException("json encode failed", e);
        }
    }

    private static String safe(String value) {
        return value == null ? "" : value;
    }
}
