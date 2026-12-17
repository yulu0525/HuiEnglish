package com.hx.huixienglish.application.service;

import com.hx.huixienglish.application.dto.AiDtos;
import com.hx.huixienglish.application.port.LlmClient;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/**
 * 各 AI 场景的提示词模板（全部在服务端组装，客户端不能注入 system prompt）。
 */
public final class PromptTemplates {

    public static final String SCENE_ARTICLE = "article";
    public static final String SCENE_REWRITE = "rewrite";
    public static final String SCENE_EXPLAIN = "explain";
    public static final String SCENE_CHAT = "chat";
    public static final String SCENE_ROOT_STORY = "root_story";
    public static final String SCENE_DAILY_SENTENCE = "daily_sentence";
    public static final String SCENE_PHRASE_STORY = "phrase_story";

    private static final Set<String> SUPPORTED = Set.of(SCENE_ARTICLE, SCENE_REWRITE, SCENE_EXPLAIN,
            SCENE_CHAT, SCENE_ROOT_STORY, SCENE_DAILY_SENTENCE, SCENE_PHRASE_STORY);

    private PromptTemplates() {
    }

    public static boolean supports(String scene) {
        return scene != null && SUPPORTED.contains(scene);
    }

    public static List<LlmClient.ChatMessage> build(String scene, AiDtos.AiStreamRequest req) {
        List<LlmClient.ChatMessage> messages = new ArrayList<>();
        switch (scene) {
            case SCENE_ARTICLE -> {
                String level = level(req.cefrLevel());
                int wordCount = clamp(req.wordCount() == null ? 300 : req.wordCount(), 80, 800);
                String topic = blankTo(req.topic(), "daily life");
                String words = req.words() == null || req.words().isEmpty() ? "" : String.join(", ", req.words());
                StringBuilder user = new StringBuilder();
                user.append("Write an English reading article for Chinese English learners.\n")
                        .append("Topic: ").append(topic).append("\n")
                        .append("CEFR level: ").append(level).append("\n")
                        .append("Target length: about ").append(wordCount).append(" words.\n");
                if (!words.isBlank()) {
                    user.append("Try to include these words naturally: ").append(words).append(".\n");
                }
                user.append("Requirements: output ONLY the article body in plain English text, ")
                        .append("3-6 short paragraphs separated by a blank line. ")
                        .append("Do not output a title, markdown, bullet points, Chinese text, explanations or notes.");
                messages.add(new LlmClient.ChatMessage("system",
                        "You are an experienced English reading material writer. You write clear, natural, level-appropriate English."));
                messages.add(new LlmClient.ChatMessage("user", user.toString()));
            }
            case SCENE_REWRITE -> {
                String level = level(req.cefrLevel());
                String source = blankTo(req.prompt(), "");
                messages.add(new LlmClient.ChatMessage("system",
                        "You simplify or adjust English texts to a target CEFR level without losing the original meaning."));
                messages.add(new LlmClient.ChatMessage("user",
                        "Rewrite the following text at CEFR " + level + ". Output plain English text only, no explanations.\n\n" + source));
            }
            case SCENE_EXPLAIN -> {
                String word = blankTo(req.topic(), blankTo(req.prompt(), ""));
                messages.add(new LlmClient.ChatMessage("system",
                        "You are a bilingual English tutor for Chinese learners. Explain words clearly and accurately in Chinese."));
                messages.add(new LlmClient.ChatMessage("user",
                        "请讲解英文单词或短语：\"" + word + "\"。请按以下顺序用中文回答：1. 中文释义（按词性分点）；2. 记忆方法（词根词缀或联想，若不确定可省略）；3. 常用搭配 2-3 个，每个配英文例句和中文翻译；4. 易混词提醒。不要编造词源，不确定时直接说明。"));
            }
            case SCENE_CHAT -> {
                messages.add(new LlmClient.ChatMessage("system",
                        "You are a friendly English conversation partner for a Chinese learner at CEFR " + level(req.cefrLevel())
                                + ". Reply in simple natural English, 2-4 sentences, and end with a follow-up question. If the user writes Chinese, still reply in English."));
                messages.add(new LlmClient.ChatMessage("user", blankTo(req.prompt(), blankTo(req.topic(), "Hello!"))));
            }
            case SCENE_ROOT_STORY -> {
                String root = blankTo(req.topic(), blankTo(req.prompt(), ""));
                messages.add(new LlmClient.ChatMessage("system",
                        "You write short memorable word-root stories for Chinese English learners."));
                messages.add(new LlmClient.ChatMessage("user",
                        "请用约 150 字中文讲一个帮助记忆词根/词缀 \"" + root + "\" 的小故事，并列出 4 个包含该词根的英文单词（带中文释义）。只输出故事正文，不要 markdown。"));
            }
            case SCENE_DAILY_SENTENCE -> {
                String level = level(req.cefrLevel());
                messages.add(new LlmClient.ChatMessage("system",
                        "You create one daily English sentence for learners with a Chinese translation."));
                messages.add(new LlmClient.ChatMessage("user",
                        "生成一句 CEFR " + level + " 难度的实用英文句子。格式严格为两行：第一行英文句子，第二行中文翻译。不要输出其他内容。"));
            }
            case SCENE_PHRASE_STORY -> {
                String words = req.words() == null ? "" : String.join(", ", req.words());
                messages.add(new LlmClient.ChatMessage("system",
                        "You write short English passages that naturally connect given vocabulary words."));
                messages.add(new LlmClient.ChatMessage("user",
                        "Write a short English passage (about " + clamp(req.wordCount() == null ? 120 : req.wordCount(), 60, 500)
                                + " words) at CEFR " + level(req.cefrLevel()) + " that naturally uses these words: "
                                + (words.isBlank() ? blankTo(req.topic(), "the given topic") : words)
                                + ". Output plain English text only, no title, no markdown."));
            }
            default -> throw new IllegalArgumentException("unsupported scene");
        }
        return messages;
    }

    private static String level(String cefr) {
        if (cefr == null || cefr.isBlank()) {
            return "B1";
        }
        return cefr.trim().toUpperCase();
    }

    private static String blankTo(String value, String fallback) {
        return value == null || value.isBlank() ? fallback : value.trim();
    }

    private static int clamp(int value, int min, int max) {
        return Math.max(min, Math.min(max, value));
    }
}
