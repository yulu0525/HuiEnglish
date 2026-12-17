package com.hx.huixienglish.application.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.hx.huixienglish.application.dto.SceneDtos;
import com.hx.huixienglish.application.port.CipherProvider;
import com.hx.huixienglish.application.port.LlmClient;
import com.hx.huixienglish.application.support.BusinessException;
import com.hx.huixienglish.application.support.ErrorCode;
import com.hx.huixienglish.domain.entity.AiProvider;
import com.hx.huixienglish.domain.entity.AiUsage;
import com.hx.huixienglish.domain.entity.SceneCatalog;
import com.hx.huixienglish.domain.entity.SceneWords;
import com.hx.huixienglish.domain.mapper.AiProviderMapper;
import com.hx.huixienglish.domain.mapper.AiUsageMapper;
import com.hx.huixienglish.domain.mapper.SceneCatalogMapper;
import com.hx.huixienglish.domain.mapper.SceneWordsMapper;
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
public class SceneService {

    private static final String SCENE_CATALOG = "scene_catalog";
    private static final String SCENE_WORDS = "scene_words";
    private static final String DEFAULT_CATALOG_KEY = "default";
    private static final Pattern KEY_RE = Pattern.compile("^[a-z][a-z0-9_]{1,29}$");
    private static final Pattern WORD_RE = Pattern.compile("^[a-z][a-z' -]{0,39}$");
    private static final int MAX_SCENES = 16;
    private static final int MIN_SCENES = 6;
    private static final int MAX_GROUPS = 5;
    private static final int MAX_WORDS_PER_GROUP = 10;
    private static final int MAX_WORD_LEN = 40;

    private final SceneCatalogMapper sceneCatalogMapper;
    private final SceneWordsMapper sceneWordsMapper;
    private final AiProviderMapper providerMapper;
    private final AiUsageMapper usageMapper;
    private final QuotaService quotaService;
    private final CipherProvider cipherProvider;
    private final LlmClient llmClient;
    private final ObjectMapper objectMapper;

    // ------------------------------------------------------------ 场景清单

    /**
     * 获取场景清单：优先返回已缓存的 AI 清单（全局共享），refresh=true 或首次调用时由 AI 生成并缓存。
     */
    public SceneDtos.SceneCatalogResponse listScenes(Long userId, boolean refresh) {
        if (!refresh) {
            SceneDtos.CatalogPayload cached = readCatalog();
            if (cached != null && cached.scenes() != null && !cached.scenes().isEmpty()) {
                return new SceneDtos.SceneCatalogResponse(cached.scenes(), true);
            }
        }

        AiProvider provider = requireProvider();
        String apiKey = requireKey(provider);
        quotaService.ensureTokenAvailable(userId);

        int providerMax = provider.getMaxTokens() == null ? 1800 : provider.getMaxTokens();
        int maxTokens = Math.max(1200, Math.min(providerMax, 2000));
        List<LlmClient.ChatMessage> messages = List.of(
                new LlmClient.ChatMessage("system",
                        "You design a practical English vocabulary learning app for Chinese college students (CET-4/6 level). "
                                + "Generate a curated list of 12 real-life scenes/environments where learners need English words. "
                                + "Cover diverse scenarios such as airport & flights, restaurant ordering, hotel stay, seeing a doctor, "
                                + "shopping, campus life, office work, business meetings, banking, public transport, renting an apartment, "
                                + "travel & sightseeing, gym & fitness, online life. "
                                + "Each scene must have: \"key\" (lowercase snake_case English id, unique, e.g. airport, restaurant), "
                                + "\"nameEn\" (2-5 English words), \"nameZh\" (2-8 Chinese characters), \"icon\" (one emoji), "
                                + "\"desc\" (short Chinese description of 8-24 characters describing what vocabulary is learned). "
                                + "Return ONLY a compact JSON object: "
                                + "{\"scenes\":[{\"key\":\"...\",\"nameEn\":\"...\",\"nameZh\":\"...\",\"icon\":\"...\",\"desc\":\"...\"}]}. "
                                + "No markdown, no explanations, no extra keys."),
                new LlmClient.ChatMessage("user", "Generate the scene list for learning practical English vocabulary.")
        );
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.6, maxTokens, messages, 45);
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmResult result = llmClient.test(call);
            SceneDtos.CatalogPayload payload = parseCatalog(result.content());
            int durationMs = (int) (System.currentTimeMillis() - start);
            quotaService.settleTokens(userId, (long) result.promptTokens() + result.completionTokens());
            recordUsage(userId, provider, SCENE_CATALOG, result.promptTokens(), result.completionTokens(),
                    payload.scenes().size(), durationMs, true, "");
            saveCatalog(payload, provider);
            return new SceneDtos.SceneCatalogResponse(payload.scenes(), false);
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(userId, provider, SCENE_CATALOG, 0, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            throw e;
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("scene catalog failed providerId={}", provider.getId(), e);
            recordUsage(userId, provider, SCENE_CATALOG, 0, 0, 0, durationMs, false,
                    String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "AI 场景清单生成失败，请稍后重试");
        }
    }

    // ------------------------------------------------------------ 场景分组单词

    /**
     * 获取某场景的分组词汇：优先返回按场景缓存的 AI 结果，refresh=true 或首次调用时由 AI 生成并缓存。
     */
    public SceneDtos.SceneWordsResponse getSceneWords(Long userId, String rawKey, boolean refresh) {
        String key = normalizeKey(rawKey);
        SceneDtos.SceneItem scene = findScene(userId, key);
        if (!refresh) {
            List<SceneDtos.SceneGroup> cached = readGroups(key);
            if (cached != null && !cached.isEmpty()) {
                return toWordsResponse(scene, cached, true);
            }
        }

        AiProvider provider = requireProvider();
        String apiKey = requireKey(provider);
        quotaService.ensureTokenAvailable(userId);

        int providerMax = provider.getMaxTokens() == null ? 2600 : provider.getMaxTokens();
        int maxTokens = Math.max(1800, Math.min(providerMax, 3400));
        List<LlmClient.ChatMessage> messages = List.of(
                new LlmClient.ChatMessage("system",
                        "You are an English vocabulary coach for Chinese learners (CET-4/6 level). "
                                + "Given ONE real-life scene, create practical word groups for studying English words in that environment. "
                                + "Return exactly 4 groups based on sub-situations or word roles (e.g. 核心动词, 人物角色, 物品设施, 常见表达). "
                                + "Each group has 8 words. Each word item is "
                                + "{\"word\":\"...\",\"gloss\":\"简体中文释义（2-20字）\",\"example\":\"自然的英文例句（6-16个词，必须包含该词或其正确变形）\",\"exampleZh\":\"例句的地道中文翻译\"}. "
                                + "\"word\" is a single English word or a very short common phrase (at most 3 words), lowercase, "
                                + "no duplicates across groups, no proper nouns. "
                                + "Group fields: \"title\" (2-6 Chinese chars), \"hint\" (4-16 Chinese chars describing the sub-situation or usage). "
                                + "Prefer practical high-frequency words, avoid repeating the same root too often. "
                                + "Return ONLY a compact JSON object: "
                                + "{\"groups\":[{\"title\":\"...\",\"hint\":\"...\",\"words\":[{\"word\":\"...\",\"gloss\":\"...\",\"example\":\"...\",\"exampleZh\":\"...\"}]}]}. "
                                + "No markdown, no explanations, no extra keys."),
                new LlmClient.ChatMessage("user",
                        "Scene: " + scene.nameZh() + " (" + scene.nameEn() + ")\nDescription: " + scene.desc()
                                + "\nScene key: " + scene.key())
        );
        LlmClient.LlmCall call = new LlmClient.LlmCall(provider.getBaseUrl(), apiKey, provider.getModelName(),
                0.55, maxTokens, messages, 60);
        long start = System.currentTimeMillis();
        try {
            LlmClient.LlmResult result = llmClient.test(call);
            List<SceneDtos.SceneGroup> groups = parseGroups(result.content());
            int totalWords = countWords(groups);
            int durationMs = (int) (System.currentTimeMillis() - start);
            quotaService.settleTokens(userId, (long) result.promptTokens() + result.completionTokens());
            recordUsage(userId, provider, SCENE_WORDS, result.promptTokens(), result.completionTokens(),
                    totalWords, durationMs, true, "");
            saveGroups(key, groups, provider);
            return toWordsResponse(scene, groups, false);
        } catch (BusinessException e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            recordUsage(userId, provider, SCENE_WORDS, 0, 0, 0, durationMs, false, String.valueOf(e.getCode()));
            throw e;
        } catch (Exception e) {
            int durationMs = (int) (System.currentTimeMillis() - start);
            log.warn("scene words failed key={} providerId={}", key, provider.getId(), e);
            recordUsage(userId, provider, SCENE_WORDS, 0, 0, 0, durationMs, false,
                    String.valueOf(ErrorCode.AI_UPSTREAM_FAILED.code()));
            throw new BusinessException(ErrorCode.AI_UPSTREAM_FAILED, "AI 场景词汇生成失败，请稍后重试");
        }
    }

    // ------------------------------------------------------------ 场景清单解析与缓存

    private SceneDtos.SceneItem findScene(Long userId, String key) {
        SceneDtos.CatalogPayload catalog = readCatalog();
        List<SceneDtos.SceneItem> scenes = catalog == null || catalog.scenes() == null ? List.of() : catalog.scenes();
        if (scenes.isEmpty()) {
            scenes = listScenes(userId, false).scenes();
        }
        for (SceneDtos.SceneItem item : scenes) {
            if (key.equals(item.key())) {
                return item;
            }
        }
        throw new BusinessException(ErrorCode.PARAM_INVALID, "场景不存在或已更新，请刷新场景清单");
    }

    private String normalizeKey(String rawKey) {
        if (rawKey == null || rawKey.isBlank()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "缺少场景标识");
        }
        String key = rawKey.trim().toLowerCase();
        if (!KEY_RE.matcher(key).matches()) {
            throw new BusinessException(ErrorCode.PARAM_INVALID, "场景标识不合法");
        }
        return key;
    }

    private SceneDtos.CatalogPayload parseCatalog(String content) {
        try {
            JsonNode root = readRoot(content);
            JsonNode arr = root.get("scenes");
            if (arr == null || !arr.isArray()) {
                throw new IllegalStateException("model output has no scenes array");
            }
            Set<String> usedKeys = new HashSet<>();
            List<SceneDtos.SceneItem> scenes = new ArrayList<>();
            for (JsonNode node : arr) {
                if (scenes.size() >= MAX_SCENES) {
                    break;
                }
                if (!node.isObject()) {
                    continue;
                }
                String key = clean(node.path("key").asText("")).toLowerCase().replaceAll("[^a-z0-9_]", "_");
                while (key.startsWith("_")) {
                    key = key.substring(1);
                }
                if (!KEY_RE.matcher(key).matches() || !usedKeys.add(key)) {
                    continue;
                }
                String nameEn = clean(node.path("nameEn").asText(""));
                String nameZh = clean(node.path("nameZh").asText(""));
                String icon = cleanIcon(node.path("icon").asText(""));
                String desc = clean(node.path("desc").asText(""));
                if (nameEn.isEmpty() || nameZh.isEmpty()) {
                    continue;
                }
                scenes.add(new SceneDtos.SceneItem(key, limit(nameEn, 60), limit(nameZh, 24), icon, limit(desc, 40)));
            }
            if (scenes.size() < MIN_SCENES) {
                throw new IllegalStateException("model returned too few scenes: " + scenes.size());
            }
            return new SceneDtos.CatalogPayload(scenes);
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            throw new IllegalStateException("parse scene catalog failed: " + e.getMessage(), e);
        }
    }

    private void saveCatalog(SceneDtos.CatalogPayload payload, AiProvider provider) {
        try {
            String json = objectMapper.writeValueAsString(payload);
            LocalDateTime now = LocalDateTime.now();
            SceneCatalog existing = sceneCatalogMapper.selectById(DEFAULT_CATALOG_KEY);
            if (existing == null) {
                SceneCatalog row = new SceneCatalog();
                row.setCatalogKey(DEFAULT_CATALOG_KEY);
                row.setPayloadJson(json);
                row.setProviderId(provider.getId());
                row.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                row.setCreatedAt(now);
                row.setUpdatedAt(now);
                sceneCatalogMapper.insert(row);
            } else {
                existing.setPayloadJson(json);
                existing.setProviderId(provider.getId());
                existing.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                existing.setUpdatedAt(now);
                sceneCatalogMapper.updateById(existing);
            }
        } catch (Exception e) {
            log.warn("save scene catalog cache failed", e);
        }
    }

    private SceneDtos.CatalogPayload readCatalog() {
        try {
            SceneCatalog row = sceneCatalogMapper.selectById(DEFAULT_CATALOG_KEY);
            if (row == null || row.getPayloadJson() == null || row.getPayloadJson().isBlank()) {
                return null;
            }
            return objectMapper.readValue(row.getPayloadJson(), SceneDtos.CatalogPayload.class);
        } catch (Exception e) {
            return null;
        }
    }

    // ------------------------------------------------------------ 分组词汇解析与缓存

    private List<SceneDtos.SceneGroup> parseGroups(String content) {
        try {
            JsonNode root = readRoot(content);
            JsonNode arr = root.get("groups");
            if (arr == null || !arr.isArray()) {
                throw new IllegalStateException("model output has no groups array");
            }
            Set<String> usedWords = new HashSet<>();
            List<SceneDtos.SceneGroup> groups = new ArrayList<>();
            int totalWords = 0;
            for (JsonNode node : arr) {
                if (groups.size() >= MAX_GROUPS) {
                    break;
                }
                if (!node.isObject()) {
                    continue;
                }
                String title = clean(node.path("title").asText(""));
                String hint = clean(node.path("hint").asText(""));
                if (title.isEmpty()) {
                    title = "场景词汇";
                }
                JsonNode wordArr = node.get("words");
                if (wordArr == null || !wordArr.isArray()) {
                    continue;
                }
                List<SceneDtos.SceneWordItem> words = new ArrayList<>();
                for (JsonNode wn : wordArr) {
                    if (words.size() >= MAX_WORDS_PER_GROUP) {
                        break;
                    }
                    if (!wn.isObject()) {
                        continue;
                    }
                    String word = cleanWord(wn.path("word").asText(""));
                    if (word.isEmpty() || !usedWords.add(word)) {
                        continue;
                    }
                    String gloss = clean(wn.path("gloss").asText(""));
                    if (gloss.isEmpty()) {
                        usedWords.remove(word);
                        continue;
                    }
                    String example = clean(wn.path("example").asText(""));
                    String exampleZh = clean(wn.path("exampleZh").asText(""));
                    if (example.isEmpty()) {
                        exampleZh = "";
                    }
                    words.add(new SceneDtos.SceneWordItem(word, limit(gloss, 40),
                            limit(example, 220), limit(exampleZh, 180)));
                }
                if (words.isEmpty()) {
                    continue;
                }
                groups.add(new SceneDtos.SceneGroup(limit(title, 20), limit(hint, 40), words));
                totalWords += words.size();
            }
            if (groups.size() < 2 || totalWords < 8) {
                throw new IllegalStateException("model returned too few scene words: groups="
                        + groups.size() + " words=" + totalWords);
            }
            return groups;
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            throw new IllegalStateException("parse scene words failed: " + e.getMessage(), e);
        }
    }

    private void saveGroups(String key, List<SceneDtos.SceneGroup> groups, AiProvider provider) {
        try {
            String json = objectMapper.writeValueAsString(new SceneDtos.SceneWordsPayload(groups));
            LocalDateTime now = LocalDateTime.now();
            SceneWords existing = sceneWordsMapper.selectById(key);
            if (existing == null) {
                SceneWords row = new SceneWords();
                row.setSceneKey(key);
                row.setPayloadJson(json);
                row.setProviderId(provider.getId());
                row.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                row.setCreatedAt(now);
                row.setUpdatedAt(now);
                sceneWordsMapper.insert(row);
            } else {
                existing.setPayloadJson(json);
                existing.setProviderId(provider.getId());
                existing.setModelName(provider.getModelName() == null ? "" : provider.getModelName());
                existing.setUpdatedAt(now);
                sceneWordsMapper.updateById(existing);
            }
        } catch (Exception e) {
            log.warn("save scene words cache failed key={}", key, e);
        }
    }

    private List<SceneDtos.SceneGroup> readGroups(String key) {
        try {
            SceneWords row = sceneWordsMapper.selectById(key);
            if (row == null || row.getPayloadJson() == null || row.getPayloadJson().isBlank()) {
                return null;
            }
            SceneDtos.SceneWordsPayload payload = objectMapper.readValue(row.getPayloadJson(),
                    SceneDtos.SceneWordsPayload.class);
            if (payload == null || payload.groups() == null || payload.groups().isEmpty()) {
                return null;
            }
            return payload.groups();
        } catch (Exception e) {
            return null;
        }
    }

    private SceneDtos.SceneWordsResponse toWordsResponse(SceneDtos.SceneItem scene,
                                                         List<SceneDtos.SceneGroup> groups, boolean cached) {
        return new SceneDtos.SceneWordsResponse(scene.key(), scene.nameEn(), scene.nameZh(), scene.icon(),
                scene.desc(), groups, cached);
    }

    private int countWords(List<SceneDtos.SceneGroup> groups) {
        int n = 0;
        for (SceneDtos.SceneGroup g : groups) {
            n += g.words() == null ? 0 : g.words().size();
        }
        return n;
    }

    // ------------------------------------------------------------ 通用工具

    private JsonNode readRoot(String content) throws Exception {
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
        return objectMapper.readTree(text.substring(open, close + 1));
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

    private String cleanWord(String raw) {
        String text = clean(raw).toLowerCase();
        if (text.isEmpty() || text.length() > MAX_WORD_LEN || !WORD_RE.matcher(text).matches()) {
            return "";
        }
        if (text.contains("  ") || text.startsWith(" ") || text.endsWith(" ")) {
            return "";
        }
        String[] parts = text.split(" ");
        if (parts.length > 3) {
            return "";
        }
        for (String p : parts) {
            if (p.startsWith("'") || p.startsWith("-") || p.endsWith("-")) {
                return "";
            }
        }
        return text;
    }

    private String cleanIcon(String raw) {
        String icon = raw == null ? "" : raw.trim();
        if (icon.isEmpty()) {
            return "";
        }
        int cp = icon.codePointCount(0, icon.length());
        if (cp > 2) {
            int end = icon.offsetByCodePoints(0, 2);
            icon = icon.substring(0, end);
        }
        // 仅保留表情/符号，过滤掉普通英文单词图标
        for (int i = 0; i < icon.length(); ) {
            int code = icon.codePointAt(i);
            if (code < 0x2000 && code != 0x20) {
                return "";
            }
            i += Character.charCount(code);
        }
        return icon;
    }

    private String limit(String text, int max) {
        if (text == null) {
            return "";
        }
        return text.length() <= max ? text : text.substring(0, max);
    }

    // ------------------------------------------------------------ 模型与用量

    private AiProvider requireProvider() {
        AiProvider provider = selectDefaultProvider();
        if (provider == null) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED);
        }
        if (!Boolean.TRUE.equals(provider.getIsEnabled())) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_DISABLED);
        }
        return provider;
    }

    private String requireKey(AiProvider provider) {
        String apiKey = decryptKey(provider);
        if (apiKey.isBlank()) {
            throw new BusinessException(ErrorCode.AI_PROVIDER_NOT_CONFIGURED, "所选模型尚未配置 API Key");
        }
        return apiKey;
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

    private void recordUsage(Long userId, AiProvider provider, String usageScene, int promptTokens,
                             int completionTokens, int itemCount, int durationMs, boolean ok, String errorCode) {
        try {
            AiUsage usage = new AiUsage();
            usage.setUserId(userId);
            usage.setProviderId(provider.getId());
            usage.setModelName(provider.getModelName());
            usage.setRequestId("");
            usage.setUsageScene(usageScene);
            usage.setPromptTokens(promptTokens);
            usage.setCompletionTokens(completionTokens);
            usage.setItemCount(itemCount);
            usage.setDurationMs(durationMs);
            usage.setIsOk(ok);
            usage.setErrorCode(errorCode == null ? "" : errorCode);
            usage.setCreatedAt(LocalDateTime.now());
            usageMapper.insert(usage);
        } catch (Exception e) {
            log.warn("record scene usage failed", e);
        }
    }
}
