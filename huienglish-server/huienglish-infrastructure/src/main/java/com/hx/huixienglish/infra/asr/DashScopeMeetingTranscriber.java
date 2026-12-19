package com.hx.huixienglish.infra.asr;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.hx.huixienglish.application.config.AppProperties;
import com.hx.huixienglish.application.port.MeetingAudioTranscriber;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;

/**
 * 阿里云百炼 Paraformer-v2 录音文件识别（异步 HTTP API）：
 * 1) 提交任务：传入会议音频的 OSS 预签名 URL，开启 diarization_enabled 返回说话人 speaker_id 与句级时间戳；
 * 2) 轮询任务直到 SUCCEEDED，下载 transcription_url 对应的 JSON；
 * 3) 归一化为带 beginMs/endMs 与 speakerKey(S0/S1...) 的发言列表。
 */
@Slf4j
@Component
@RequiredArgsConstructor
@ConditionalOnProperty(prefix = "app.meeting", name = "asr-provider", havingValue = "dashscope", matchIfMissing = true)
public class DashScopeMeetingTranscriber implements MeetingAudioTranscriber {

    private final AppProperties properties;
    private final ObjectMapper objectMapper;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(10))
            .version(HttpClient.Version.HTTP_1_1)
            .build();

    @Override
    public String provider() {
        return "dashscope";
    }

    @Override
    public boolean isConfigured() {
        String key = properties.getMeeting().getDashscope().getApiKey();
        return key != null && !key.trim().isEmpty();
    }

    @Override
    public String configurationHint() {
        return "尚未配置会议转写服务：请在服务端设置 DASHSCOPE_API_KEY（阿里云百炼 Paraformer 录音文件识别）";
    }

    @Override
    public AsrResult transcribe(AsrRequest request) {
        if (!isConfigured()) {
            throw new IllegalStateException(configurationHint());
        }
        if (request.audioUrl() == null || request.audioUrl().isBlank()) {
            throw new IllegalStateException("缺少可被转写服务访问的音频 URL：请确认 OSS 已配置且公网预签名地址可生成");
        }
        AppProperties.Meeting.DashScope cfg = properties.getMeeting().getDashscope();
        String apiKey = cfg.getApiKey().trim();
        String base = trimTrailingSlash(cfg.getBaseUrl());
        long deadline = System.currentTimeMillis() + Math.max(30, cfg.getTimeoutSeconds()) * 1000L;

        String taskId = submitTask(base, apiKey, cfg, request);
        log.info("meeting asr task submitted taskId={} fileName={} expectedSpeakers={}",
                taskId, request.fileName(), request.expectedSpeakers());
        JsonNode output = pollTask(base, apiKey, cfg, taskId, deadline);
        String transcriptionUrl = findTranscriptionUrl(output);
        if (transcriptionUrl.isEmpty()) {
            throw new IllegalStateException("转写任务已完成但未返回识别结果地址，请稍后重试");
        }
        JsonNode transcript = downloadResult(transcriptionUrl, cfg);
        return parseTranscript(transcript, taskId);
    }

    // ------------------------------------------------------------ 提交 / 轮询

    private String submitTask(String base, String apiKey, AppProperties.Meeting.DashScope cfg, AsrRequest request) {
        ObjectNode body = objectMapper.createObjectNode();
        body.put("model", cfg.getModel());
        ObjectNode input = body.putObject("input");
        ArrayNode urls = input.putArray("file_urls");
        urls.add(request.audioUrl());
        ObjectNode parameters = body.putObject("parameters");
        ArrayNode channel = parameters.putArray("channel_id");
        channel.add(0);
        parameters.put("disfluency_removal_enabled", false);
        parameters.put("timestamp_alignment_enabled", true);
        ArrayNode languageHints = parameters.putArray("language_hints");
        languageHints.add("zh");
        languageHints.add("en");
        parameters.put("diarization_enabled", request.diarizationEnabled());
        if (request.diarizationEnabled() && request.expectedSpeakers() >= 2 && request.expectedSpeakers() <= 100) {
            parameters.put("speaker_count", request.expectedSpeakers());
        }
        HttpRequest httpRequest = HttpRequest.newBuilder(URI.create(base + "/services/audio/asr/transcription"))
                .timeout(Duration.ofSeconds(Math.max(10, cfg.getRequestTimeoutSeconds())))
                .header("Authorization", "Bearer " + apiKey)
                .header("Content-Type", "application/json")
                .header("X-DashScope-Async", "enable")
                .header("X-DashScope-OssResourceResolve", "enable")
                .POST(HttpRequest.BodyPublishers.ofString(body.toString(), StandardCharsets.UTF_8))
                .build();
        JsonNode json = sendForJson(httpRequest, "提交转写任务");
        JsonNode output = json.path("output");
        String taskId = output.path("task_id").asText("");
        if (taskId.isEmpty()) {
            throw new IllegalStateException("提交转写任务失败：" + describeError(json, "未返回 task_id"));
        }
        return taskId;
    }

    private JsonNode pollTask(String base, String apiKey, AppProperties.Meeting.DashScope cfg, String taskId, long deadline) {
        long pollMs = Math.max(200, cfg.getPollIntervalMs());
        String lastStatus = "PENDING";
        while (true) {
            HttpRequest httpRequest = HttpRequest.newBuilder(URI.create(base + "/tasks/" + taskId))
                    .timeout(Duration.ofSeconds(Math.max(10, cfg.getRequestTimeoutSeconds())))
                    .header("Authorization", "Bearer " + apiKey)
                    .header("X-DashScope-Async", "enable")
                    .POST(HttpRequest.BodyPublishers.noBody())
                    .build();
            JsonNode json = sendForJson(httpRequest, "查询转写任务");
            JsonNode output = json.path("output");
            String status = output.path("task_status").asText("");
            lastStatus = status.isEmpty() ? lastStatus : status;
            if ("SUCCEEDED".equalsIgnoreCase(status)) {
                return output;
            }
            if ("FAILED".equalsIgnoreCase(status) || "CANCELED".equalsIgnoreCase(status)
                    || "UNKNOWN".equalsIgnoreCase(status) || "CANCELLED".equalsIgnoreCase(status)) {
                throw new IllegalStateException("转写任务失败（" + status + "）：" + describeError(json, "上游未返回原因"));
            }
            if (System.currentTimeMillis() + pollMs > deadline) {
                throw new IllegalStateException("转写任务超时（taskId=" + taskId + "，最后状态=" + lastStatus + "），请稍后重试");
            }
            try {
                Thread.sleep(pollMs);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException("转写任务被中断", e);
            }
        }
    }

    private String findTranscriptionUrl(JsonNode output) {
        JsonNode results = output.path("results");
        String firstError = "";
        if (results.isArray()) {
            for (JsonNode result : results) {
                String subtaskStatus = result.path("subtask_status").asText("");
                String url = result.path("transcription_url").asText("");
                if ("SUCCEEDED".equalsIgnoreCase(subtaskStatus) && !url.isEmpty()) {
                    return url;
                }
                String code = result.path("code").asText("");
                String message = result.path("message").asText("");
                if (!code.isEmpty() || !message.isEmpty()) {
                    firstError = code + " " + message;
                }
            }
        }
        if (!firstError.isEmpty()) {
            throw new IllegalStateException("转写子任务失败：" + sanitize(firstError));
        }
        return "";
    }

    private JsonNode downloadResult(String url, AppProperties.Meeting.DashScope cfg) {
        try {
            HttpRequest request = HttpRequest.newBuilder(URI.create(url))
                    .timeout(Duration.ofSeconds(Math.max(20, cfg.getRequestTimeoutSeconds())))
                    .GET()
                    .build();
            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (response.statusCode() / 100 != 2) {
                throw new IllegalStateException("下载转写结果失败（HTTP " + response.statusCode() + "）");
            }
            return objectMapper.readTree(response.body());
        } catch (IllegalStateException e) {
            throw e;
        } catch (Exception e) {
            if (e instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            throw new IllegalStateException("下载转写结果失败：" + sanitize(e.getMessage()), e);
        }
    }

    // ------------------------------------------------------------ 结果解析

    private AsrResult parseTranscript(JsonNode root, String taskId) {
        long durationMs = root.path("properties").path("original_duration_in_milliseconds").asLong(0);
        List<Utterance> raw = new ArrayList<>();
        JsonNode transcripts = root.path("transcripts");
        if (transcripts.isArray()) {
            for (JsonNode transcript : transcripts) {
                JsonNode sentences = transcript.path("sentences");
                if (!sentences.isArray()) {
                    continue;
                }
                for (JsonNode sentence : sentences) {
                    String text = cleanText(sentence.path("text").asText(""));
                    if (text.isEmpty()) {
                        continue;
                    }
                    int begin = Math.max(0, sentence.path("begin_time").asInt(0));
                    int end = Math.max(begin, sentence.path("end_time").asInt(begin));
                    String speaker = normalizeSpeakerKey(sentence.get("speaker_id"));
                    raw.add(new Utterance(speaker, begin, end, text));
                }
            }
        }
        raw.sort(Comparator.comparingInt(Utterance::beginMs).thenComparingInt(Utterance::endMs));
        List<Utterance> merged = new ArrayList<>();
        for (Utterance item : raw) {
            if (!merged.isEmpty()) {
                Utterance last = merged.get(merged.size() - 1);
                String lastText = last.text();
                boolean sameSpeaker = last.speakerKey().equals(item.speakerKey());
                int gap = item.beginMs() - last.endMs();
                boolean shortGap = gap >= -300 && gap <= 500;
                // 同一说话人、间隔极短且合并后长度适中的相邻句合并为一个发言片段，便于阅读与标注
                boolean reasonableLength = lastText.length() + item.text().length() <= 160;
                boolean sentenceEnd = endsWithSentencePunctuation(lastText);
                if (sameSpeaker && shortGap && reasonableLength && !sentenceEnd) {
                    merged.set(merged.size() - 1, new Utterance(last.speakerKey(), last.beginMs(),
                            Math.max(last.endMs(), item.endMs()), lastText + item.text()));
                    continue;
                }
            }
            merged.add(item);
        }
        if (durationMs <= 0 && !merged.isEmpty()) {
            durationMs = merged.get(merged.size() - 1).endMs();
        }
        return new AsrResult(provider(), taskId, durationMs, merged);
    }

    private static boolean endsWithSentencePunctuation(String text) {
        if (text.isEmpty()) {
            return false;
        }
        char c = text.charAt(text.length() - 1);
        return c == '。' || c == '！' || c == '？' || c == '.' || c == '!' || c == '?';
    }

    private static String normalizeSpeakerKey(JsonNode node) {
        if (node == null || node.isNull() || node.isMissingNode()) {
            return "S0";
        }
        String raw = node.asText("0").trim();
        if (raw.isEmpty()) {
            raw = "0";
        }
        raw = raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9_]", "");
        if (raw.isEmpty()) {
            raw = "0";
        }
        String key = raw.startsWith("S") ? raw : "S" + raw;
        return key.length() > 24 ? key.substring(0, 24) : key;
    }

    private JsonNode sendForJson(HttpRequest request, String action) {
        try {
            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            String body = response.body() == null ? "" : response.body();
            JsonNode json;
            try {
                json = objectMapper.readTree(body);
            } catch (Exception parseError) {
                throw new IllegalStateException(action + "失败：上游返回非 JSON 内容（HTTP " + response.statusCode() + "）");
            }
            if (response.statusCode() / 100 != 2) {
                throw new IllegalStateException(action + "失败：" + describeError(json, "HTTP " + response.statusCode()));
            }
            return json;
        } catch (IllegalStateException e) {
            throw e;
        } catch (Exception e) {
            if (e instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            throw new IllegalStateException(action + "失败：" + sanitize(e.getMessage()), e);
        }
    }

    private static String describeError(JsonNode json, String fallback) {
        if (json == null) {
            return fallback;
        }
        String code = json.path("code").asText("");
        String message = json.path("message").asText("");
        if (message.isEmpty()) {
            JsonNode output = json.path("output");
            code = output.path("code").asText(code);
            message = output.path("message").asText("");
        }
        if (message.isEmpty() && code.isEmpty()) {
            return fallback;
        }
        return sanitize((code.isEmpty() ? "" : code + "：") + (message.isEmpty() ? fallback : message));
    }

    private static String cleanText(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.replace('\u0000', ' ').replaceAll("\\s+", " ").trim();
    }

    private static String sanitize(String message) {
        if (message == null) {
            return "未知错误";
        }
        String flat = message.replaceAll("\\s+", " ").trim();
        return flat.length() > 300 ? flat.substring(0, 300) : flat;
    }

    private static String trimTrailingSlash(String url) {
        String base = url == null ? "" : url.trim();
        while (base.endsWith("/")) {
            base = base.substring(0, base.length() - 1);
        }
        return base;
    }
}
