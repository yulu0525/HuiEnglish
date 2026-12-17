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
import com.hx.huixienglish.domain.entity.WordExample;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import com.hx.huixienglish.domain.mapper.WordExampleMapper;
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
public class WordExamplesService {

    private static final String SCENE_WORD_EXAMPLES = "word_examples";
    private static final Pattern WORD_RE = Pattern.compile("^[a-z][a-z'-]{0,39}$");
    private static final int DEFAULT_COUNT = 5;
    private static final int MIN_COUNT = 3;
    private static final int MAX_COUNT = 8;
    private static final int MAX_STORED = 8;

    private final WordExampleMapper wordExampleMapper;
    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final ObjectMapper objectMapper;

    /**
     * 生成单词的多条 AI 例句（不同词义/搭配/场景，含中文翻译）。结果按词缓存，命中缓存不再调用模型；
     * refresh=true 时忽略缓存重新生成并覆盖。
     */
    public WordDtos.WordExamplesResponse get(Long userId, String rawWord, int rawCount, boolean refresh) {
        String word = normalizeWord(rawWord);
        int count = clampCount(rawCount);
        if (!refresh) {
            WordExample cached = wordExampleMapper.selectById(word);
            if (cached != null) {
                List<WordDtos.ExampleItem> list = readPayload(cached.getPayloadJson());
                if (list != null && list.size() >= count) {
                    return new WordDtos.WordExamplesResponse(word, list.subList(0, count), true);
                }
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

        int providerMax = provider.getMaxTokens() == null ? 1200 : provider.getMaxTokens();
        int maxTokens = Math.max(700, Math.min(providerMax, 1400));
        List<LlmClient.ChatMessage> messages = List.of(
                new LlmClient.ChatMessage("system",
                        "You are an English writing tutor for Chinese learners. Given ONE English word, "
                                + "write " + count + " natural, grammatically correct example sentences that show "
                                + "different meanings, collocations or real-life scenes of the word. "
                                + "Each sentence must use the target word (any correct inflected form), be 8-18 words long, "
                                + "and the scenes must be different (e.g. 日常, 校园, 工作, 旅行, 科技, 健康, 购物, 运动). "
                                + "Return ONLY a compact JSON object: "
                                + "{\"examples\":[{\"en\":\"English sentence\",\"zh\":\"地道简体中文翻译\",\"scene\":\"2-4字中文场景标签\"}]}. "
                                + "No markdown, no explanations, no extra keys."),
                new LlmClient.ChatMessage("user", "Target word: " + word + "\nSentence count: " + count));
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.65, maxTokens, messages, 45);
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmResult result = llmClient.test(call);
            List<WordDtos.ExampleItem> items = parsePayload(result.content(), count);
            int durationMs = (int) (System.currentTimeMillis() - start);
            quotaService.settleTokens(userId, (long) result.promptTokens() + result.completionTokens());
            recordUsage(userId, provider, result.promptTokens(), result.completionTokens(), items.size(), durationMs, true, "");
            saveCache(word, items, provider);
            return new WordDtos.WordExamplesResponse(word, items, false);
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(userId, provider, 0, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            throw e;
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("word examples failed word={} providerId={}", word, provider.getId(), e);
            recordUsage(userId, provider, 0, 0, 0, durationMs, false,
                    String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "AI 例句生成失败，请稍后重试");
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

    private int clampCount(int rawCount) {
        if (rawCount <= 0) {
            return DEFAULT_COUNT;
        }
        return Math.max(MIN_COUNT, Math.min(MAX_COUNT, rawCount));
    }

    private List<WordDtos.ExampleItem> parsePayload(String content, int count) {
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
            JsonNode arr = root.get("examples");
            if (arr == null || !arr.isArray()) {
                throw new IllegalStateException("model output has no examples array");
            }
            Set<String> usedEn = new HashSet<>();
            List<WordDtos.ExampleItem> out = new ArrayList<>();
            for (JsonNode node : arr) {
                if (out.size() >= MAX_STORED) {
                    break;
                }
                if (!node.isObject()) {
                    continue;
                }
                String en = clean(node.path("en").asText(""));
                String zh = clean(node.path("zh").asText(""));
                String scene = clean(node.path("scene").asText(""));
                if (en.length() < 8 || zh.length() < 2) {
                    continue;
                }
                if (en.length() > 240) {
                    en = en.substring(0, 240);
                }
                if (zh.length() > 160) {
                    zh = zh.substring(0, 160);
                }
                if (scene.length() > 10) {
                    scene = scene.substring(0, 10);
                }
                String key = en.toLowerCase();
                if (!usedEn.add(key)) {
                    continue;
                }
                out.add(new WordDtos.ExampleItem(en, zh, scene));
            }
            if (out.isEmpty()) {
                throw new IllegalStateException("model returned no valid examples");
            }
            if (out.size() > count) {
                return new ArrayList<>(out.subList(0, count));
            }
            return out;
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            throw new IllegalStateException("parse word examples payload failed: " + e.getMessage(), e);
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

    private void saveCache(String word, List<WordDtos.ExampleItem> items, AiProvider provider) {
        try {
            String json = objectMapper.writeValueAsString(new WordDtos.ExamplesPayload(items));
            LocalDateTime now = LocalDateTime.now();
            WordExample existing = wordExampleMapper.selectById(word);
            if (existing == null) {
                WordExample row = new WordExample();
                row.setWord(word);
                row.setPayloadJson(json);
                row.setProviderId(provider.getId());
                row.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                row.setCreatedAt(now);
                row.setUpdatedAt(now);
                wordExampleMapper.insert(row);
            } else {
                existing.setPayloadJson(json);
                existing.setProviderId(provider.getId());
                existing.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                existing.setUpdatedAt(now);
                wordExampleMapper.updateById(existing);
            }
        } catch (Exception e) {
            log.warn("save word examples cache failed word={}", word, e);
        }
    }

    private List<WordDtos.ExampleItem> readPayload(String json) {
        if (json == null || json.isBlank()) {
            return null;
        }
        try {
            WordDtos.ExamplesPayload payload = objectMapper.readValue(json, WordDtos.ExamplesPayload.class);
            if (payload == null || payload.examples() == null || payload.examples().isEmpty()) {
                return null;
            }
            return payload.examples();
        } catch (Exception e) {
            return null;
        }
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
                             int itemCount, int durationMs, boolean ok, String errorCode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(userId);
            usage.setProviderId(provider.getId());
            usage.setModelName(provider.getModelName());
            usage.setRequestId("");
            usage.setUsageScene(SCENE_WORD_EXAMPLES);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setItemCount(itemCount);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record word examples usage failed", e);
        }
    }
}
