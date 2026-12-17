package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.WordDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.entity.WordAssoc;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import com.hx.huixienglish.domain.mapper.WordAssocMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

@Slf4j
@Service
@RequiredArgsConstructor
public class WordAssocService {

    private static final String SCENE_WORD_ASSOC = "word_assoc";
    private static final Pattern WORD_RE = Pattern.compile("^[a-z][a-z'-]{0,39}$");
    private static final int MAX_PER_LAYER = 8;

    private final WordAssocMapper wordAssocMapper;
    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final ObjectMapper objectMapper;

    /**
     * 获取单词的四层联想：形近 / 关联 / 同类 / 场景。结果按词永久缓存，命中缓存不再调用模型。
     */
    public WordDtos.WordAssocResponse get(Long userId, String rawWord) {
        String word = normalizeWord(rawWord);
        WordAssoc cached = wordAssocMapper.selectById(word);
        if (cached != null) {
            WordDtos.AssocPayload payload = readPayload(cached.getPayloadJson());
            if (hasItems(payload)) {
                return toResponse(word, payload, true);
            }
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

        int providerMax = provider.getMaxTokens() == null ? 1400 : provider.getMaxTokens();
        int maxTokens = Math.max(900, Math.min(providerMax, 1600));
        List<LlmClient.ChatMessage> messages = List.of(
                new LlmClient.ChatMessage("system",
                        "You build an English vocabulary association network for Chinese learners. "
                                + "Given ONE English word, return ONLY a compact JSON object with exactly four arrays: "
                                + "\"similar\" (words with similar spelling that are easy to confuse, e.g. adapt -> adopt, adept), "
                                + "\"related\" (word-family / morphological / root-related words or high-frequency collocations, single words only), "
                                + "\"category\" (same semantic category, synonyms and antonyms), "
                                + "\"scene\" (words that naturally appear in the same real-life scene or topic, e.g. airport, luggage for travel). "
                                + "Each array has 6 items. Every item is {\"word\":\"lowercase single English word\",\"gloss\":\"简短简体中文释义\"}. "
                                + "Use base words, no phrases, no duplicates across arrays, never include the target word. "
                                + "No markdown, no explanations, no extra keys."),
                new LlmClient.ChatMessage("user", "Target word: " + word));
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.35, maxTokens, messages, 45);
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmResult result = llmClient.test(call);
            WordDtos.AssocPayload payload = parsePayload(result.content(), word);
            int durationMs = (int) (System.currentTimeMillis() - start);
            quotaService.settleTokens(userId, (long) result.promptTokens() + result.completionTokens());
            recordUsage(userId, provider, result.promptTokens(), result.completionTokens(), durationMs, true, "");
            saveCache(word, payload, provider);
            return toResponse(word, payload, false);
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(userId, provider, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            throw e;
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("word assoc failed word={} providerId={}", word, provider.getId(), e);
            recordUsage(userId, provider, 0, 0, durationMs, false, String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "联想词生成失败，请稍后重试");
        }
    }

    // ------------------------------------------------------------ 解析与缓存

    private String normalizeWord(String rawWord) {
        if (rawWord == null || rawWord.isBlank()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "缺少单词参数");
        }
        String word = rawWord.trim().toLowerCase().replace('\u2019', '\'').replace('\u2018', '\'');
        if (!WORD_RE.matcher(word).matches()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "仅支持单个英文单词");
        }
        return word;
    }

    private WordDtos.AssocPayload parsePayload(String content, String target) {
        try {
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
            JsonNode root = objectMapper.readTree(text.substring(open, close + 1));
            Set<String> used = new HashSet<>();
            used.add(target);
            List<WordDtos.AssocItem> similar = parseLayer(root, "similar", used);
            List<WordDtos.AssocItem> related = parseLayer(root, "related", used);
            List<WordDtos.AssocItem> category = parseLayer(root, "category", used);
            List<WordDtos.AssocItem> scene = parseLayer(root, "scene", used);
            WordDtos.AssocPayload payload = new WordDtos.AssocPayload(similar, related, category, scene);
            if (!hasItems(payload)) {
                throw new IllegalStateException("model returned empty association layers");
            }
            return payload;
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            throw new IllegalStateException("parse word association payload failed: " + e.getMessage(), e);
        }
    }

    private List<WordDtos.AssocItem> parseLayer(JsonNode root, String field, Set<String> used) {
        List<WordDtos.AssocItem> out = new ArrayList<>();
        JsonNode arr = root.get(field);
        if (arr == null || !arr.isArray()) {
            return out;
        }
        for (JsonNode node : arr) {
            if (out.size() >= MAX_PER_LAYER) {
                break;
            }
            String raw;
            String gloss;
            if (node.isObject()) {
                raw = node.path("word").asText("");
                gloss = node.path("gloss").asText("");
            } else if (node.isTextual()) {
                raw = node.asText("");
                gloss = "";
            } else {
                continue;
            }
            String word = raw == null ? "" : raw.trim().toLowerCase();
            if (!WORD_RE.matcher(word).matches() || !used.add(word)) {
                continue;
            }
            String g = gloss == null ? "" : gloss.trim().replaceAll("\\s+", " ");
            if (g.length() > 60) {
                g = g.substring(0, 60);
            }
            out.add(new WordDtos.AssocItem(word, g));
        }
        return out;
    }

    private boolean hasItems(WordDtos.AssocPayload payload) {
        if (payload == null) {
            return false;
        }
        return notEmpty(payload.similar()) || notEmpty(payload.related())
                || notEmpty(payload.category()) || notEmpty(payload.scene());
    }

    private static boolean notEmpty(List<?> list) {
        return list != null && !list.isEmpty();
    }

    private void saveCache(String word, WordDtos.AssocPayload payload, AiProvider provider) {
        try {
            String json = objectMapper.writeValueAsString(payload);
            LocalDateTime now = LocalDateTime.now();
            WordAssoc existing = wordAssocMapper.selectById(word);
            if (existing == null) {
                WordAssoc row = new WordAssoc();
                row.setWord(word);
                row.setPayloadJson(json);
                row.setProviderId(provider.getId());
                row.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                row.setCreatedAt(now);
                row.setUpdatedAt(now);
                wordAssocMapper.insert(row);
            } else {
                existing.setPayloadJson(json);
                existing.setProviderId(provider.getId());
                existing.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                existing.setUpdatedAt(now);
                wordAssocMapper.updateById(existing);
            }
        } catch (Exception e) {
            log.warn("save word assoc cache failed word={}", word, e);
        }
    }

    private WordDtos.AssocPayload readPayload(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            return objectMapper.readValue(json, WordDtos.AssocPayload.class);
        } catch (Exception e) {
            return null;
        }
    }

    private WordDtos.WordAssocResponse toResponse(String word, WordDtos.AssocPayload payload, boolean cached) {
        List<WordDtos.AssocItem> similar = payload.similar() == null ? List.of() : payload.similar();
        List<WordDtos.AssocItem> related = payload.related() == null ? List.of() : payload.related();
        List<WordDtos.AssocItem> category = payload.category() == null ? List.of() : payload.category();
        List<WordDtos.AssocItem> scene = payload.scene() == null ? List.of() : payload.scene();
        return new WordDtos.WordAssocResponse(word, similar, related, category, scene, cached);
    }

    // ------------------------------------------------------------ 模型与用量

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
            usage.setUsageScene(SCENE_WORD_ASSOC);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record word assoc usage failed", e);
        }
    }
}
