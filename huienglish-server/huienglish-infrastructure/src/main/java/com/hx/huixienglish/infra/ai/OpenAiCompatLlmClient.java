package com.hx.huixienglish.infra.ai;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.hx.huixienglish.application.port.LlmClient;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.function.Consumer;
import java.util.stream.Stream;

/**
 * OpenAI 兼容协议客户端：通义千问（DashScope compatible-mode）、DeepSeek 以及任意兼容端点通用。
 * 使用 JDK 17 自带 HttpClient，SSE 以逐行读取方式解析，不依赖 WebFlux。
 */
@Slf4j
@Component
public class OpenAiCompatLlmClient implements LlmClient {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(10))
            .version(HttpClient.Version.HTTP_1_1)
            .build();

    @Override
    public LlmResult stream(LlmCall call, Consumer<String> onDelta) {
        long start = System.currentTimeMillis();
        ObjectNode body = buildBody(call, true);
        String url = endpoint(call.baseUrl());
        HttpRequest request = HttpRequest.newBuilder(URI.create(url))
                .timeout(Duration.ofSeconds(call.timeoutSeconds() + 10L))
                .header("Content-Type", "application/json")
                .header("Accept", "text/event-stream")
                .header("Authorization", "Bearer " + call.apiKey())
                .POST(HttpRequest.BodyPublishers.ofString(body.toString(), StandardCharsets.UTF_8))
                .build();
        StringBuilder content = new StringBuilder();
        int[] tokens = new int[2];
        try {
            HttpResponse<Stream<String>> response = httpClient.send(request, HttpResponse.BodyHandlers.ofLines());
            if (response.statusCode() / 100 != 2) {
                String errBody = response.body().limit(20).reduce("", (a, b) -> a + "\n" + b);
                throw new IllegalStateException("upstream status " + response.statusCode() + ": " + abbreviate(errBody));
            }
            try (Stream<String> lines = response.body()) {
                lines.forEach(line -> handleLine(line, content, tokens, onDelta));
            }
            if (content.length() == 0) {
                throw new IllegalStateException("upstream returned empty content");
            }
            int promptTokens = tokens[0] > 0 ? tokens[0] : estimateTokens(body.toString());
            int completionTokens = tokens[1] > 0 ? tokens[1] : estimateTokens(content.toString());
            return new LlmResult(content.toString(), promptTokens, completionTokens,
                    System.currentTimeMillis() - start);
        } catch (IOException e) {
            throw new IllegalStateException("AI upstream io error: " + e.getMessage(), e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("AI upstream interrupted", e);
        }
    }

    @Override
    public LlmResult test(LlmCall call) {
        long start = System.currentTimeMillis();
        ObjectNode body = buildBody(call, false);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint(call.baseUrl())))
                .timeout(Duration.ofSeconds(call.timeoutSeconds() + 5L))
                .header("Content-Type", "application/json")
                .header("Authorization", "Bearer " + call.apiKey())
                .POST(HttpRequest.BodyPublishers.ofString(body.toString(), StandardCharsets.UTF_8))
                .build();
        try {
            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (response.statusCode() / 100 != 2) {
                throw new IllegalStateException("upstream status " + response.statusCode() + ": " + abbreviate(response.body()));
            }
            JsonNode json = MAPPER.readTree(response.body());
            String content = json.path("choices").path(0).path("message").path("content").asText("");
            int promptTokens = json.path("usage").path("prompt_tokens").asInt(0);
            int completionTokens = json.path("usage").path("completion_tokens").asInt(0);
            return new LlmResult(content, promptTokens, completionTokens, System.currentTimeMillis() - start);
        } catch (IOException e) {
            throw new IllegalStateException("AI upstream io error: " + e.getMessage(), e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("AI upstream interrupted", e);
        }
    }

    private void handleLine(String rawLine, StringBuilder content, int[] tokens, Consumer<String> onDelta) {
        String line = rawLine == null ? "" : rawLine.trim();
        if (line.isEmpty() || line.startsWith(":") || line.startsWith("event:") || line.startsWith("id:")) {
            return;
        }
        if (!line.startsWith("data:")) {
            return;
        }
        String payload = line.substring(5).trim();
        if (payload.isEmpty() || "[DONE]".equals(payload)) {
            return;
        }
        try {
            JsonNode node = MAPPER.readTree(payload);
            JsonNode usage = node.get("usage");
            if (usage != null && !usage.isNull()) {
                if (usage.has("prompt_tokens")) {
                    tokens[0] = usage.path("prompt_tokens").asInt(0);
                }
                if (usage.has("completion_tokens")) {
                    tokens[1] = usage.path("completion_tokens").asInt(0);
                }
            }
            JsonNode deltaNode = node.path("choices").path(0);
            String delta = deltaNode.path("delta").path("content").asText("");
            if (delta.isEmpty()) {
                delta = deltaNode.path("text").asText("");
            }
            if (!delta.isEmpty()) {
                content.append(delta);
                onDelta.accept(delta);
            }
        } catch (Exception e) {
            log.debug("skip unparsable SSE line: {}", abbreviate(payload));
        }
    }

    private static ObjectNode buildBody(LlmCall call, boolean stream) {
        ObjectNode root = MAPPER.createObjectNode();
        root.put("model", call.model());
        root.put("stream", stream);
        root.put("temperature", call.temperature());
        // 兼容参数名：max_tokens 为 OpenAI 兼容端点通用字段
        root.put("max_tokens", call.maxTokens());
        ArrayNode messages = root.putArray("messages");
        List<ChatMessage> list = call.messages();
        for (ChatMessage msg : list) {
            ObjectNode m = messages.addObject();
            m.put("role", msg.role());
            m.put("content", msg.content());
        }
        return root;
    }

    private static String endpoint(String baseUrl) {
        String base = baseUrl == null ? "" : baseUrl.trim();
        while (base.endsWith("/")) {
            base = base.substring(0, base.length() - 1);
        }
        if (base.endsWith("/chat/completions")) {
            return base;
        }
        return base + "/chat/completions";
    }

    private static int estimateTokens(String text) {
        if (text == null || text.isEmpty()) {
            return 0;
        }
        // 粗略估算：英文约 4 字符 / token，中文约 1.5 字符 / token，统一按 2 字符估算
        return Math.max(1, text.length() / 2);
    }

    private static String abbreviate(String s) {
        if (s == null) {
            return "";
        }
        String flat = s.replaceAll("\\s+", " ").trim();
        return flat.length() > 300 ? flat.substring(0, 300) : flat;
    }
}
